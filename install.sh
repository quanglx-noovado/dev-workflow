#!/bin/bash
# Cài hoặc cập nhật phần chạy trên máy: chép lib và lệnh dw vào ~/.dev-workflow, thêm quyền vào ~/.claude/settings.json.
# Không đụng tới cấu hình repo đã có. Dùng: ./install.sh [--yes] [--no-settings]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
home="${DW_HOME:-$HOME/.dev-workflow}"
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
yes=false; with_settings=true
for a in "$@"; do case "$a" in --yes) yes=true ;; --no-settings) with_settings=false ;; *) echo "Không hiểu: $a" >&2; exit 1 ;; esac; done

for tool in git jq perl docker; do command -v "$tool" >/dev/null 2>&1 || { echo "Thiếu $tool. Cài rồi chạy lại (macOS: brew install $tool)." >&2; exit 1; }; done

mkdir -p "$home/templates" "$home/lib" "$home/bin" "$home/repos"
cp "$here"/plugin/lib/*.sh "$home/lib/"
cp "$here"/plugin/templates/*.sh "$home/templates/"
cp "$here/plugin/bin/dw" "$home/bin/dw"; chmod +x "$home/bin/dw"
echo "Đã chép vào $home"

if [ "$with_settings" = true ]; then
  echo; echo "Sẽ thêm các quyền sau vào $settings (giữ nguyên phần đang có, lưu bản cũ thành .bak):"
  jq . "$here/plugin/settings.example.json"
  if [ "$yes" = false ]; then printf 'Thêm? [y/N] '; read -r answer; case "$answer" in y|Y) ;; *) with_settings=false ;; esac; fi
fi
if [ "$with_settings" = true ]; then
  mkdir -p "$(dirname "$settings")"; [ -s "$settings" ] || echo '{}' >"$settings"
  jq -e 'type == "object"' "$settings" >/dev/null || { echo "$settings không phải JSON hợp lệ, không sửa." >&2; exit 1; }
  cp "$settings" "$settings.bak"
  jq -s '.[0] as $old | .[1].permissions as $new | $old
    | .permissions.deny = ((($old.permissions.deny // []) + $new.deny) | unique)
    | .permissions.ask = ((($old.permissions.ask // []) + $new.ask) | unique)' \
    "$settings.bak" "$here/plugin/settings.example.json" >"$settings.tmp" && mv "$settings.tmp" "$settings"
  echo "Đã cập nhật $settings"
fi
cat <<MSG

Còn ba bước:
1. Kiểm Docker trên máy này có cách ly được không:
     $home/bin/dw selftest
2. Trong Claude Code, cài plugin rồi khởi động lại:
     /plugin marketplace add $here
     /plugin install dev-workflow@dev-workflow
3. Trong mỗi repo muốn dùng, chạy ở terminal:
     $home/bin/dw init
   Gõ gọn thành "dw init": echo 'export PATH="$home/bin:\$PATH"' >> ~/.zshrc
MSG
