#!/bin/bash
# Tests for dev-workflow, no Docker needed. For the real isolation test: tests/docker.sh or dw selftest.
cd "$(dirname "$0")/.." || exit 1
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export DW_HOME="$work/.dev-workflow" GIT_CONFIG_GLOBAL="$work/gitconfig"
git config --global user.email t@t; git config --global user.name t; git config --global init.defaultBranch main
root=$PWD; ok=0; bad=0; n=0
is() { if [ "$2" = "$3" ]; then ok=$((ok + 1)); else bad=$((bad + 1)); printf 'BAD  %s\n     expected: %s\n     got: %s\n' "$1" "$2" "$3"; fi; }
has() { case "$3" in *"$2"*) ok=$((ok + 1)) ;; *) bad=$((bad + 1)); printf 'BAD  %s\n     missing: %s\n     got: %s\n' "$1" "$2" "$3" ;; esac; }

guard() { # session cwd command
  jq -n --arg s "$1" --arg d "$2" --arg c "$3" '{session_id: $s, cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' | bash plugin/hooks/test-guard.sh 2>"$work/err"
}
edit() { jq -n --arg s "$1" --arg p "$2" '{session_id: $s, cwd: "/", tool_name: "Edit", tool_input: {file_path: $p}}' | bash plugin/hooks/test-guard.sh 2>"$work/err"; }
stop() { jq -n --arg s "$1" --argjson a "$2" '{session_id: $s, stop_hook_active: $a}' | bash plugin/hooks/check-on-stop.sh; }
repo() { # name [check.sh content]; sets $r
  r="$work/$1"; git init -q "$r"; git -C "$r" remote add origin "git@github.com:acme/$1.git"
  echo 'a' >"$r/a.go"; echo '.env' >"$r/.gitignore"; git -C "$r" add .; git -C "$r" commit -qm init
  r=$(cd "$r" && pwd -P)
  if [ -n "${2:-}" ]; then mkdir -p "$DW_HOME/repos/acme__$1"; printf 'echo x >>"%s"\n%s\n' "$work/$1.runs" "$2" >"$DW_HOME/repos/acme__$1/check.sh"; fi
}
runs() { [ -f "$work/$1.runs" ] && wc -l <"$work/$1.runs" | tr -d ' ' || echo 0; }

# --- test-guard: command table
while IFS="$(printf '\t')" read -r want cmd; do
  guard s0 "$work" "$cmd"; case $? in 2) got=block ;; 0) got=allow ;; *) got="error $?" ;; esac
  is "command: $cmd" "$want" "$got"; n=$((n + 1))
done <tests/commands.tsv
guard s0 "$work" "$(printf 'docker exec -i app bash <<EOT\nphp artisan test\nEOT')"; is "heredoc into bash" 2 $?
guard s0 "$work" "$(printf 'cat > note.md <<EOT\nphp artisan test\nEOT')"; is "heredoc into a file" 0 $?

# --- test-guard: blocks when broken
echo 'junk' | bash plugin/hooks/test-guard.sh 2>/dev/null; is "broken hook input" 2 $?
mkdir "$work/bin"; for t in bash cat dirname git perl tr sed; do ln -s "$(command -v $t)" "$work/bin/$t"; done
echo '{}' | PATH="$work/bin" bash plugin/hooks/test-guard.sh 2>"$work/err"; is "blocks without jq" 2 $?
has "says how to install jq" "jq" "$(cat "$work/err")"
has "Stop warns without jq" "NOT CHECKED" "$(echo '{}' | PATH="$work/bin" bash plugin/hooks/check-on-stop.sh)"

# --- check.sh belongs to the user
repo own 'exit 0'
edit s1 "$DW_HOME/repos/acme__own/check.sh"; is "edit check.sh" 2 $?
edit s1 "$DW_HOME/repos/acme__own/check.sh.proposed"; is "write a proposal" 0 $?
edit s1 "$DW_HOME/repos/acme__own/known-failing.txt"; is "edit known-failing" 2 $?
guard s1 "$r" "echo x >> $DW_HOME/repos/acme__own/known-failing.txt"; is "append to known-failing" 2 $?
guard s1 "$r" "mv $DW_HOME/repos/acme__own/check.sh.proposed $DW_HOME/repos/acme__own/check.sh"; is "mv over check.sh" 2 $?
guard s1 "$r" "echo 'exit 0' > \"\$(dw path)/check.sh\""; is "overwrite check.sh" 2 $?
guard s1 "$r" "cat \"\$(dw path)/check.sh\""; is "read check.sh" 0 $?

# --- check-on-stop
repo clean 'exit 0'; guard c1 "$r" ls
is "silent without code changes" "" "$(stop c1 false)"; is "no check without code changes" 0 "$(runs clean)"

repo pass 'exit 0'; guard p1 "$r" ls; echo b >"$r/a.go"
is "code changed, silent on pass" "" "$(stop p1 false)"; is "code changed, check runs" 1 "$(runs pass)"
stop p1 false >/dev/null; is "code unchanged, no second check" 1 "$(runs pass)"
git -C "$r" commit -qam x; stop p1 false >/dev/null; is "a commit without code changes, no second check" 1 "$(runs pass)"
echo c >"$r/new.go"; stop p1 false >/dev/null; is "a new file triggers a check" 2 "$(runs pass)"
echo d >"$r/README.md"; stop p1 false >/dev/null; is "docs changed after a pass, no second check" 2 "$(runs pass)"

repo warn 'echo "WARNING: x was NOT run"; exit 0'; guard g1 "$r" ls; echo b >"$r/a.go"
has "a pass with a warning is shown to the user" "was NOT run" "$(stop g1 false)"; is "the warning is shown once" "" "$(stop g1 false)"
echo c >"$r/a.go"; (cd "$r" && "$root/plugin/bin/dw" check >/dev/null)
has "still shown when Claude ran dw check first" "was NOT run" "$(stop g1 false)"

repo legacy "printf 'C\\341\\272\\242NH B\\303\\201O: x\\n'; exit 0"; guard l1 "$r" ls; echo b >"$r/a.go"
has "warnings of checks created before 0.4.0" ": x" "$(stop l1 false)"

repo docs 'exit 1'; guard d1 "$r" ls; echo hi >"$r/README.md"
is "docs only, no check" "" "$(stop d1 false)"

repo commit 'echo broken; exit 1'; guard k1 "$r" ls; echo b >"$r/a.go"; git -C "$r" commit -qam broken
out=$(stop k1 false); is "committed broken code is still blocked" block "$(echo "$out" | jq -r .decision)"
has "with the log" broken "$out"

repo three 'exit 1'; guard t1 "$r" ls; echo 1 >"$r/a.go"
has "attempt 1" "attempt 1/3" "$(stop t1 false)"; echo 2 >"$r/a.go"
has "attempt 2" "attempt 2/3" "$(stop t1 true)"; echo 3 >"$r/a.go"
has "attempt 3 says stop" "STOP FIXING" "$(stop t1 true)"
out=$(stop t1 true); is "then stopping is allowed" null "$(echo "$out" | jq -r .decision)"; has "the user is told" "STILL FAILING" "$out"
is "no new check for code Claude gave up on" 3 "$(runs three)"
echo 4 >"$r/a.go"; has "a new turn starts counting again" "attempt 1/3" "$(stop t1 false)"

repo api 'exit 0'; api=$r; repo web 'exit 1'; web=$r
edit m1 "$api/a.go"; edit m1 "$web/a.go"; echo b >"$api/a.go"; echo b >"$web/a.go"
out=$(stop m1 false); has "names the failing repo" "=== $web" "$out"; is "checks the other repo too" 1 "$(runs api)"
case "$out" in *"=== $api"*) is "does not blame the passing repo" no yes ;; *) ok=$((ok + 1)) ;; esac

repo nocheck; guard n1 "$r" ls; echo b >"$r/a.go"
has "no check yet" "NOT CHECKED" "$(stop n1 false)"; is "reminded only once" "" "$(stop n1 false)"

repo slow 'sleep 30'; guard w1 "$r" ls; echo b >"$r/a.go"
has "timeout" "timed out" "$(DW_TIMEOUT=2 stop w1 false)"
has "timeout, later turns still mention it" "NOT CHECKED" "$(DW_TIMEOUT=2 stop w1 false)"; is "timeout, code unchanged, no second check" 1 "$(runs slow)"
echo c >"$r/a.go"; DW_TIMEOUT=2 stop w1 false >/dev/null; is "timeout, code changed, check runs" 2 "$(runs slow)"

repo talk 'exit 1'; guard y1 "$r" ls; echo b >"$r/a.go"
has "the first failure blocks" "attempt 1/3" "$(stop y1 false)"
has "still blocked when nothing was fixed" "attempt 2/3" "$(stop y1 true)"; is "no second run when nothing was fixed" 1 "$(runs talk)"
out=$(stop y1 false); is "a later turn may stop" null "$(echo "$out" | jq -r .decision)"; has "but the failure is still mentioned" "STILL FAILING" "$out"
is "talking does not run the check" 1 "$(runs talk)"
echo c >"$r/a.go"; has "a fix triggers a check" "attempt 1/3" "$(stop y1 false)"; is "the fix is checked" 2 "$(runs talk)"
printf 'exit 0\n' >"$DW_HOME/repos/acme__talk/check.sh"; is "a new check.sh runs again, silent on pass" "" "$(stop y1 false)"

repo plan 'exit 1'; guard x1 "$r" ls; echo b >"$r/a.go"; guard x2 "$r" ls
is "another session is not blamed for earlier changes" "" "$(stop x2 false)"

# --- dw
repo cli 'echo "args:$*"; exit 0'; dw="$root/plugin/bin/dw"
has "dw path" "repos/acme__cli" "$(cd "$r" && "$dw" path)"
has "dw check -- runs part of the tests" "args:--filter=A" "$(cd "$r" && "$dw" check -- --filter=A)"
has "a partial run is not a pass" "args:" "$(cd "$r" && "$dw" check)"
has "dw check does not run again" "unchanged" "$(cd "$r" && "$dw" check)"
guard z1 "$r" ls; is "the repo is still clean" "" "$(git -C "$r" status --porcelain)"
git -C "$r" worktree add -q "$work/cli-wt"; has "worktrees share the config" "repos/acme__cli" "$(cd "$work/cli-wt" && "$dw" path)"
git -C "$r" remote set-url origin https://gitlab.com/team/sub/cli.git/; has "nested https remote" "repos/sub__cli" "$(cd "$r" && "$dw" path)"

# --- install.sh
HOME="$work/home"; export HOME; mkdir -p "$HOME/.claude"
echo '{"model":"opus","permissions":{"allow":["Bash(ls)"],"deny":["Read(./x)"]}}' >"$HOME/.claude/settings.json"
PATH="$PATH" ./install.sh --yes >/dev/null; ./install.sh --yes >/dev/null
s="$HOME/.claude/settings.json"
is "install keeps existing settings" 'opus Bash(ls) true' "$(jq -r '[.model, .permissions.allow[0], (.permissions.deny | index("Read(./x)") != null)] | join(" ")' "$s")"
is "installing twice adds no duplicates" true "$(jq '.permissions.deny | length == (unique | length) and length == 7' "$s")"

echo; echo "Command table: $n. OK: $ok. Bad: $bad."
[ "$bad" -eq 0 ]
