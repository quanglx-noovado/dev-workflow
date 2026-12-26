#!/bin/bash
# PreToolUse(Bash, Edit, Write): ghi nhớ repo mà phiên này đụng tới, và chặn lệnh chạy test trực tiếp.
# Chỉ chống lỡ tay: script tự gọi test bên trong thì hook không thấy.
here=$(cd "$(dirname "$0")" && pwd)

block() { echo "dev-workflow: $1" >&2; exit 2; }

for tool in jq perl git; do
  command -v "$tool" >/dev/null 2>&1 || block "máy thiếu '$tool' nên không kiểm được lệnh có an toàn không. Báo người dùng cài (macOS: brew install $tool)."
done
. "$here/../lib/core.sh" || block "không đọc được lib/core.sh."

input=$(cat)
printf '%s' "$input" | jq -e 'type == "object"' >/dev/null 2>&1 || block "không đọc được dữ liệu hook."
field() { printf '%s' "$input" | jq -r "$1 // \"\""; }

session=$(field .session_id | tr -c 'A-Za-z0-9_\n-' '_')
target=$(field '.tool_input.file_path // .tool_input.notebook_path')
if [ -n "$target" ]; then dir=$(dirname "$target"); else dir=$(field .cwd); fi
while [ -n "$dir" ] && [ ! -d "$dir" ] && [ "$dir" != / ] && [ "$dir" != . ]; do dir=$(dirname "$dir"); done
if [ -n "$session" ] && [ -d "$dir" ]; then
  dw_track "$session" "$dir" || block "không ghi được vào $DW_HOME/state."
fi

OWNED="check.sh, known-failing.txt và phần cài đặt trong $DW_HOME là của người dùng. Ghi đề xuất vào check.sh.proposed rồi nhờ họ xem và tự áp dụng."
if [ "$(field .tool_name)" != Bash ]; then
  case "$target" in "$DW_HOME"/repos/*/check.sh | "$DW_HOME"/repos/*/known-failing.txt | "$DW_HOME"/lib/* | "$DW_HOME"/bin/*) block "$OWNED" ;; esac
  exit 0
fi
command=$(field .tool_input.command)
# Ghi đè check.sh bằng lệnh shell, khi lệnh có nhắc tới thư mục cấu hình hoặc đang đứng trong đó.
in_config=false
case "$dir/" in "$DW_HOME"/*) in_config=true ;; esac
case "$command" in *"$(basename "$DW_HOME")"* | *"dw path"* | *DW_HOME*) in_config=true ;; esac
if [ "$in_config" = true ] && printf '%s' "$command" | tr '\n' ' ' | grep -Eq \
  '(>|(^|[^[:alnum:]_.-])(mv|cp|ln|tee|rm|chmod|install|truncate|dd|perl|sed[[:space:]]+-[[:alpha:]]*i)[[:space:]])[^;&|]*(check\.sh|known-failing\.txt)([^[:alnum:]_.-]|$)'; then
  block "$OWNED"
fi
found=$(printf '%s' "$command" | perl "$here/find-test.pl")
case $? in
  0) exit 0 ;;
  1) [ "$found" = "dw init" ] && block "dw init quyết định check gồm gì và bỏ qua test nào, nên người dùng tự chạy ở terminal. Hãy nhờ họ."
     block "lệnh này chạy test trực tiếp ($found), có thể xoá dữ liệu DB dùng chung.
Hãy chạy 'dw check' để test trong môi trường cách ly. Chỉ chạy một test: 'dw check -- <tham số cho test runner>'.
Repo chưa có check thì nhờ người dùng chạy 'dw init' ở terminal. Đừng tìm lệnh khác để lách." ;;
  *) block "không phân tích được lệnh." ;;
esac
