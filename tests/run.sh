#!/bin/bash
# Test của dev-workflow, không cần Docker. Bài thử cách ly thật: tests/docker.sh hoặc dw selftest.
cd "$(dirname "$0")/.." || exit 1
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export DW_HOME="$work/.dev-workflow" GIT_CONFIG_GLOBAL="$work/gitconfig"
git config --global user.email t@t; git config --global user.name t; git config --global init.defaultBranch main
root=$PWD; ok=0; bad=0; n=0
is() { if [ "$2" = "$3" ]; then ok=$((ok + 1)); else bad=$((bad + 1)); printf 'SAI  %s\n     mong đợi: %s\n     nhận được: %s\n' "$1" "$2" "$3"; fi; }
has() { case "$3" in *"$2"*) ok=$((ok + 1)) ;; *) bad=$((bad + 1)); printf 'SAI  %s\n     thiếu: %s\n     nhận được: %s\n' "$1" "$2" "$3" ;; esac; }

guard() { # session cwd command
  jq -n --arg s "$1" --arg d "$2" --arg c "$3" '{session_id: $s, cwd: $d, tool_name: "Bash", tool_input: {command: $c}}' | bash plugin/hooks/test-guard.sh 2>"$work/err"
}
edit() { jq -n --arg s "$1" --arg p "$2" '{session_id: $s, cwd: "/", tool_name: "Edit", tool_input: {file_path: $p}}' | bash plugin/hooks/test-guard.sh 2>"$work/err"; }
stop() { jq -n --arg s "$1" --argjson a "$2" '{session_id: $s, stop_hook_active: $a}' | bash plugin/hooks/check-on-stop.sh; }
repo() { # tên [nội dung check.sh]; đặt $r
  r="$work/$1"; git init -q "$r"; git -C "$r" remote add origin "git@github.com:acme/$1.git"
  echo 'a' >"$r/a.go"; echo '.env' >"$r/.gitignore"; git -C "$r" add .; git -C "$r" commit -qm init
  r=$(cd "$r" && pwd -P)
  if [ -n "${2:-}" ]; then mkdir -p "$DW_HOME/repos/acme__$1"; printf 'echo x >>"%s"\n%s\n' "$work/$1.runs" "$2" >"$DW_HOME/repos/acme__$1/check.sh"; fi
}
runs() { [ -f "$work/$1.runs" ] && wc -l <"$work/$1.runs" | tr -d ' ' || echo 0; }

# --- test-guard: bảng lệnh
while IFS="$(printf '\t')" read -r want cmd; do
  guard s0 "$work" "$cmd"; case $? in 2) got=block ;; 0) got=allow ;; *) got="lỗi $?" ;; esac
  is "lệnh: $cmd" "$want" "$got"; n=$((n + 1))
done <tests/commands.tsv
guard s0 "$work" "$(printf 'docker exec -i app bash <<EOT\nphp artisan test\nEOT')"; is "heredoc vào bash" 2 $?
guard s0 "$work" "$(printf 'cat > note.md <<EOT\nphp artisan test\nEOT')"; is "heredoc vào file" 0 $?

# --- test-guard: hỏng thì chặn
echo 'rác' | bash plugin/hooks/test-guard.sh 2>/dev/null; is "dữ liệu hook hỏng" 2 $?
mkdir "$work/bin"; for t in bash cat dirname git perl tr sed; do ln -s "$(command -v $t)" "$work/bin/$t"; done
echo '{}' | PATH="$work/bin" bash plugin/hooks/test-guard.sh 2>"$work/err"; is "thiếu jq thì chặn" 2 $?
has "thiếu jq thì nói cách cài" "jq" "$(cat "$work/err")"
has "Stop thiếu jq thì cảnh báo" "CHƯA ĐƯỢC KIỂM" "$(echo '{}' | PATH="$work/bin" bash plugin/hooks/check-on-stop.sh)"

# --- check.sh là của người dùng
repo own 'exit 0'
edit s1 "$DW_HOME/repos/acme__own/check.sh"; is "sửa check.sh" 2 $?
edit s1 "$DW_HOME/repos/acme__own/check.sh.proposed"; is "viết đề xuất" 0 $?
edit s1 "$DW_HOME/repos/acme__own/known-failing.txt"; is "sửa known-failing" 2 $?
guard s1 "$r" "echo x >> $DW_HOME/repos/acme__own/known-failing.txt"; is "ghi thêm known-failing" 2 $?
guard s1 "$r" "mv $DW_HOME/repos/acme__own/check.sh.proposed $DW_HOME/repos/acme__own/check.sh"; is "mv đè check.sh" 2 $?
guard s1 "$r" "echo 'exit 0' > \"\$(dw path)/check.sh\""; is "ghi đè check.sh" 2 $?
guard s1 "$r" "cat \"\$(dw path)/check.sh\""; is "đọc check.sh" 0 $?

# --- check-on-stop
repo clean 'exit 0'; guard c1 "$r" ls
is "không đổi code thì im lặng" "" "$(stop c1 false)"; is "không đổi code thì không check" 0 "$(runs clean)"

repo pass 'exit 0'; guard p1 "$r" ls; echo b >"$r/a.go"
is "đổi code, pass thì im lặng" "" "$(stop p1 false)"; is "đổi code thì check" 1 "$(runs pass)"
stop p1 false >/dev/null; is "code chưa đổi thì không check lại" 1 "$(runs pass)"
git -C "$r" commit -qam x; stop p1 false >/dev/null; is "commit không đổi code thì không check lại" 1 "$(runs pass)"
echo c >"$r/new.go"; stop p1 false >/dev/null; is "file mới thì check lại" 2 "$(runs pass)"
echo d >"$r/README.md"; stop p1 false >/dev/null; is "sửa tài liệu sau khi pass thì không check lại" 2 "$(runs pass)"

repo warn 'echo "CẢNH BÁO: x KHÔNG được chạy"; exit 0'; guard g1 "$r" ls; echo b >"$r/a.go"
has "pass kèm cảnh báo thì báo người dùng" "KHÔNG được chạy" "$(stop g1 false)"; is "cảnh báo chỉ hiện một lần" "" "$(stop g1 false)"
echo c >"$r/a.go"; (cd "$r" && "$root/plugin/bin/dw" check >/dev/null)
has "Claude tự chạy dw check trước thì vẫn báo người dùng" "KHÔNG được chạy" "$(stop g1 false)"

repo docs 'exit 1'; guard d1 "$r" ls; echo hi >"$r/README.md"
is "chỉ sửa tài liệu thì không check" "" "$(stop d1 false)"

repo commit 'echo hong; exit 1'; guard k1 "$r" ls; echo b >"$r/a.go"; git -C "$r" commit -qam broken
out=$(stop k1 false); is "C4: code lỗi đã commit vẫn bị chặn" block "$(echo "$out" | jq -r .decision)"
has "C4: kèm log" hong "$out"

repo three 'exit 1'; guard t1 "$r" ls; echo 1 >"$r/a.go"
has "C7: lần 1" "lần 1/3" "$(stop t1 false)"; echo 2 >"$r/a.go"
has "C7: lần 2" "lần 2/3" "$(stop t1 true)"; echo 3 >"$r/a.go"
has "C7: lần 3 yêu cầu dừng" "DỪNG SỬA" "$(stop t1 true)"
out=$(stop t1 true); is "C7: sau đó cho dừng" null "$(echo "$out" | jq -r .decision)"; has "C7: báo người dùng" "VẪN FAIL" "$out"
is "C7: không check lại code đã bó tay" 3 "$(runs three)"
echo 4 >"$r/a.go"; has "C7: lượt mới đếm lại từ đầu" "lần 1/3" "$(stop t1 false)"

repo api 'exit 0'; api=$r; repo web 'exit 1'; web=$r
edit m1 "$api/a.go"; edit m1 "$web/a.go"; echo b >"$api/a.go"; echo b >"$web/a.go"
out=$(stop m1 false); has "C5: nêu repo fail" "=== $web" "$out"; is "C5: check cả repo kia" 1 "$(runs api)"
case "$out" in *"=== $api"*) is "C5: không đổ lỗi repo pass" không có ;; *) ok=$((ok + 1)) ;; esac

repo nocheck; guard n1 "$r" ls; echo b >"$r/a.go"
has "C3: chưa có check" "CHƯA ĐƯỢC KIỂM" "$(stop n1 false)"; is "C3: chỉ nhắc một lần" "" "$(stop n1 false)"

repo slow 'sleep 30'; guard w1 "$r" ls; echo b >"$r/a.go"
has "C8: quá giờ" "quá giờ" "$(DW_TIMEOUT=2 stop w1 false)"
has "quá giờ, nói chuyện tiếp vẫn nhắc" "CHƯA ĐƯỢC KIỂM" "$(DW_TIMEOUT=2 stop w1 false)"; is "quá giờ, code chưa đổi thì không check lại" 1 "$(runs slow)"
echo c >"$r/a.go"; DW_TIMEOUT=2 stop w1 false >/dev/null; is "quá giờ, code đổi thì check lại" 2 "$(runs slow)"

repo talk 'exit 1'; guard y1 "$r" ls; echo b >"$r/a.go"
has "fail lần đầu thì chặn" "lần 1/3" "$(stop y1 false)"
has "không sửa gì vẫn bị chặn" "lần 2/3" "$(stop y1 true)"; is "không sửa gì thì không chạy lại" 1 "$(runs talk)"
out=$(stop y1 false); is "lượt nói chuyện sau thì cho dừng" null "$(echo "$out" | jq -r .decision)"; has "nhưng vẫn nhắc là fail" "VẪN FAIL" "$out"
is "nói chuyện không chạy lại check" 1 "$(runs talk)"
echo c >"$r/a.go"; has "sửa code thì check lại" "lần 1/3" "$(stop y1 false)"; is "sửa code thì chạy lại" 2 "$(runs talk)"
printf 'exit 0\n' >"$DW_HOME/repos/acme__talk/check.sh"; is "check.sh đổi thì chạy lại, pass thì im" "" "$(stop y1 false)"

repo plan 'exit 1'; guard x1 "$r" ls; echo b >"$r/a.go"; guard x2 "$r" ls
is "phiên khác không bị bắt lỗi của phiên trước" "" "$(stop x2 false)"

# --- dw
repo cli 'echo "args:$*"; exit 0'; dw="$root/plugin/bin/dw"
has "dw path" "repos/acme__cli" "$(cd "$r" && "$dw" path)"
has "dw check -- chạy một phần" "args:--filter=A" "$(cd "$r" && "$dw" check -- --filter=A)"
has "chạy một phần không tính là pass" "args:" "$(cd "$r" && "$dw" check)"
has "dw check không chạy lại" "chưa đổi" "$(cd "$r" && "$dw" check)"
guard z1 "$r" ls; is "repo vẫn sạch" "" "$(git -C "$r" status --porcelain)"
git -C "$r" worktree add -q "$work/cli-wt"; has "worktree dùng chung cấu hình" "repos/acme__cli" "$(cd "$work/cli-wt" && "$dw" path)"
git -C "$r" remote set-url origin https://gitlab.com/team/sub/cli.git/; has "remote https nhiều cấp" "repos/sub__cli" "$(cd "$r" && "$dw" path)"

# --- install.sh
HOME="$work/home"; export HOME; mkdir -p "$HOME/.claude"
echo '{"model":"opus","permissions":{"allow":["Bash(ls)"],"deny":["Read(./x)"]}}' >"$HOME/.claude/settings.json"
PATH="$PATH" ./install.sh --yes >/dev/null; ./install.sh --yes >/dev/null
s="$HOME/.claude/settings.json"
is "install giữ cấu hình cũ" 'opus Bash(ls) true' "$(jq -r '[.model, .permissions.allow[0], (.permissions.deny | index("Read(./x)") != null)] | join(" ")' "$s")"
is "install chạy hai lần không lặp quyền" true "$(jq '.permissions.deny | length == (unique | length) and length == 7' "$s")"

echo; echo "Bảng lệnh: $n. Đúng: $ok. Sai: $bad."
[ "$bad" -eq 0 ]
