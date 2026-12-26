#!/bin/bash
# Stop: repo nào có code đổi trong phiên thì chạy check. Fail thì trả lỗi về cho Claude, tối đa MAX lần liên tiếp.
MAX=3
here=$(cd "$(dirname "$0")" && pwd)

if ! command -v jq >/dev/null 2>&1; then
  printf '%s\n' '{"systemMessage":"dev-workflow: máy thiếu jq nên CODE CHƯA ĐƯỢC KIỂM. Cài: brew install jq"}'
  exit 0
fi
say() { jq -n --arg m "$1" '{systemMessage: $m}'; exit 0; }
. "$here/../lib/core.sh" || say "dev-workflow: không đọc được lib/core.sh nên CODE CHƯA ĐƯỢC KIỂM."

input=$(cat)
session=$(printf '%s' "$input" | jq -r '.session_id // ""' | tr -c 'A-Za-z0-9_\n-' '_')
active=$(printf '%s' "$input" | jq -r '.stop_hook_active // false')
[ -n "$session" ] || say "dev-workflow: không đọc được dữ liệu hook nên CODE CHƯA ĐƯỢC KIỂM."
dir="$DW_HOME/state/sessions/$session"
[ -d "$dir" ] || exit 0

warn="" fails="" failed_keys=""
note() { warn="${warn:+$warn
}$1"; }
warnings() { local w; w=$(dw_take_warnings "$1"); [ -z "$w" ] || note "dev-workflow: check của $1 pass, nhưng:
$w"; }

for record in "$dir"/[0-9]*; do
  [ -f "$record" ] || continue
  root=$(sed -n 1p "$record"); base=$(sed -n 2p "$record")
  [ -d "$root" ] || continue
  st=$(dw_state "$root")
  if ! now=$(dw_tree "$root") || [ -z "$now" ]; then
    note "dev-workflow: không đọc được code của $root nên CODE CHƯA ĐƯỢC KIỂM."; continue
  fi
  dw_code_changed "$root" "$base" "$now" || continue
  if [ ! -f "$(dw_config "$root")/check.sh" ]; then
    [ "$(cat "$st/warned" 2>/dev/null)" = "$now" ] && continue
    printf '%s' "$now" >"$st/warned"
    note "dev-workflow: $root chưa có check nên CODE CHƯA ĐƯỢC KIỂM. Chạy "dw init" ở terminal để tạo."; continue
  fi
  key=$(dw_check_key "$root" "$now")
  if dw_passed "$root" "$now"; then warnings "$root"; continue; fi
  # Code chưa đổi từ lần check hỏng trước thì không chạy lại, để nói chuyện không phải chờ check.
  retry="Sửa môi trường xong thì chạy 'dw check' để thử lại. Log: $st/check.log"
  if [ "$(cat "$st/timed-out" 2>/dev/null)" = "$key" ]; then
    note "dev-workflow: lần check trước của $root quá giờ nên CODE CHƯA ĐƯỢC KIỂM. $retry"; continue
  fi
  again=false
  if [ "$(cat "$st/failed" 2>/dev/null)" = "$key" ]; then
    if [ "$active" != true ] || [ "$(cat "$st/gave-up" 2>/dev/null)" = "$key" ]; then
      note "dev-workflow: check của $root VẪN FAIL. $retry"; continue
    fi
    again=true
  fi
  if [ "$again" = true ]; then rc=1; else dw_run_check "$root"; rc=$?; fi
  case $rc in
    0) dw_mark_passed "$root" "$key"; warnings "$root" ;;
    124) printf '%s' "$key" >"$st/timed-out"
      note "dev-workflow: check của $root chạy quá giờ nên CODE CHƯA ĐƯỢC KIỂM. Log: $st/check.log" ;;
    *) printf '%s' "$key" >"$st/failed"
      fails="$fails
=== $root ($([ "$again" = true ] && printf "code chưa đổi từ lần trước, ")log đầy đủ: $st/check.log)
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
}dev-workflow: check VẪN FAIL sau $MAX lần sửa.$fails"
elif [ "$rounds" -eq "$MAX" ]; then
  reason="Check fail lần thứ $MAX liên tiếp. DỪNG SỬA. Báo người dùng: lỗi nào còn lại, đã thử những gì, cần họ quyết định gì.$fails"
else
  reason="Check fail (lần $rounds/$MAX). Tìm nguyên nhân gốc rồi sửa. Không sửa, bỏ qua hay xoá test cũ để cho pass.
Nếu lỗi có từ trước khi bạn sửa, hoặc do Docker hay môi trường, thì đừng sửa code: báo người dùng rồi dừng.$fails"
fi
jq -n --arg r "$reason" --arg w "$warn" '{decision: "block", reason: $r} + (if $w == "" then {} else {systemMessage: $w} end)'
