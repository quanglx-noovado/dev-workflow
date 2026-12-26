#!/bin/bash
# Stop: check every repo whose code changed in this session. A failure goes back to Claude, at most MAX times in a row.
MAX=3
here=$(cd "$(dirname "$0")" && pwd)

if ! command -v jq >/dev/null 2>&1; then
  printf '%s\n' '{"systemMessage":"dev-workflow: jq is missing, so the CODE WAS NOT CHECKED. Install it: brew install jq"}'
  exit 0
fi
say() { jq -n --arg m "$1" '{systemMessage: $m}'; exit 0; }
. "$here/../lib/core.sh" || say "dev-workflow: cannot read lib/core.sh, so the CODE WAS NOT CHECKED."

input=$(cat)
session=$(printf '%s' "$input" | jq -r '.session_id // ""' | tr -c 'A-Za-z0-9_\n-' '_')
active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false')
[ -n "$session" ] || say "dev-workflow: cannot read the hook input, so the CODE WAS NOT CHECKED."
dir="$DW_HOME/state/sessions/$session"
[ -d "$dir" ] || exit 0

warn="" fails="" failed_keys=""
note() { warn="${warn:+$warn
}$1"; }
warnings() { local w; w=$(dw_take_warnings "$1"); [ -z "$w" ] || note "dev-workflow: the check of $1 passed, but:
$w"; }

for record in "$dir"/[0-9]*; do
  [ -f "$record" ] || continue
  root=$(sed -n 1p "$record"); base=$(sed -n 2p "$record")
  [ -d "$root" ] || continue
  st=$(dw_state "$root")
  if ! now=$(dw_tree "$root") || [ -z "$now" ]; then
    note "dev-workflow: cannot read the code in $root, so the CODE WAS NOT CHECKED."; continue
  fi
  dw_code_changed "$root" "$base" "$now" || continue
  if [ ! -f "$(dw_config "$root")/check.sh" ]; then
    [ "$(cat "$st/warned" 2>/dev/null)" = "$now" ] && continue
    printf '%s' "$now" >"$st/warned"
    note "dev-workflow: $root has no check, so the CODE WAS NOT CHECKED. Run 'dw init' in a terminal to create one."; continue
  fi
  key=$(dw_check_key "$root" "$now")
  if dw_passed "$root" "$now"; then warnings "$root"; continue; fi
  # Code unchanged since the last failed check: do not run it again, so a conversation never waits for a check.
  retry="If you fixed the environment, run 'dw check' to try again. Log: $st/check.log"
  if [ "$(cat "$st/timed-out" 2>/dev/null)" = "$key" ]; then
    note "dev-workflow: the last check of $root timed out, so the CODE WAS NOT CHECKED. $retry"; continue
  fi
  again=false
  if [ "$(cat "$st/failed" 2>/dev/null)" = "$key" ]; then
    if [ "$active" != true ] || [ "$(cat "$st/gave-up" 2>/dev/null)" = "$key" ]; then
      note "dev-workflow: the check of $root is STILL FAILING. $retry"; continue
    fi
    again=true
  fi
  if [ "$again" = true ]; then rc=1; else dw_run_check "$root"; rc=$?; fi
  case $rc in
    0) dw_mark_passed "$root" "$key"; warnings "$root" ;;
    124) printf '%s' "$key" >"$st/timed-out"
      note "dev-workflow: the check of $root timed out, so the CODE WAS NOT CHECKED. Log: $st/check.log" ;;
    *) printf '%s' "$key" >"$st/failed"
      fails="$fails
=== $root ($([ "$again" = true ] && printf "code unchanged since the last run, ")full log: $st/check.log)
$(tail -n 60 "$st/check.log" | tail -c 6000)
"
       failed_keys="$failed_keys$st $key
" ;;
  esac
done

rounds=0
[ "$active" = true ] && rounds=$(cat "$dir/rounds" 2>/dev/null || echo 0)
if [ -z "$fails" ]; then
  rm -f "$dir/rounds"
  [ -n "$warn" ] && say "$warn"
  exit 0
fi

rounds=$((rounds + 1)); printf '%s' "$rounds" >"$dir/rounds"
if [ "$rounds" -ge "$MAX" ]; then
  printf '%s' "$failed_keys" | while read -r st key; do printf '%s' "$key" >"$st/gave-up"; done
fi
if [ "$rounds" -gt "$MAX" ]; then
  say "${warn:+$warn
}dev-workflow: the check is STILL FAILING after $MAX attempts.$fails"
elif [ "$rounds" -eq "$MAX" ]; then
  reason="The check failed $MAX times in a row. STOP FIXING. Tell the user what still fails, what you tried and what they need to decide.$fails"
else
  reason="The check failed (attempt $rounds/$MAX). Find the root cause and fix it. Do not edit, skip or delete existing tests to make it pass.
If the failure predates your change, or comes from Docker or the environment, do not change code: tell the user and stop.$fails"
fi
jq -n --arg r "$reason" --arg w "$warn" '{decision: "block", reason: $r} + (if $w == "" then {} else {systemMessage: $w} end)'
