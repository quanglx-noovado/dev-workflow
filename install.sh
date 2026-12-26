#!/bin/bash
# Install or update the local part: copies the library and the dw command to ~/.dev-workflow, adds permissions to ~/.claude/settings.json.
# Existing repo configs are not touched. Usage: ./install.sh [--yes] [--no-settings]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
home="${DW_HOME:-$HOME/.dev-workflow}"
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
yes=false; with_settings=true
for a in "$@"; do case "$a" in --yes) yes=true ;; --no-settings) with_settings=false ;; *) echo "Unknown option: $a" >&2; exit 1 ;; esac; done

for tool in git jq perl docker; do command -v "$tool" >/dev/null 2>&1 || { echo "$tool is missing. Install it and run this again (macOS: brew install $tool)." >&2; exit 1; }; done

mkdir -p "$home/templates" "$home/lib" "$home/bin" "$home/repos"
cp "$here"/plugin/lib/*.sh "$home/lib/"
cp "$here"/plugin/templates/*.sh "$home/templates/"
cp "$here/plugin/bin/dw" "$home/bin/dw"; chmod +x "$home/bin/dw"
echo "Copied to $home"

if [ "$with_settings" = true ]; then
  echo; echo "These permissions will be added to $settings (existing entries are kept, the old file is saved as .bak):"
  jq . "$here/plugin/settings.example.json"
  if [ "$yes" = false ]; then printf 'Add them? [y/N] '; read -r answer; case "$answer" in y|Y) ;; *) with_settings=false ;; esac; fi
fi
if [ "$with_settings" = true ]; then
  mkdir -p "$(dirname "$settings")"; [ -s "$settings" ] || echo '{}' >"$settings"
  jq -e 'type == "object"' "$settings" >/dev/null || { echo "$settings is not valid JSON, not changed." >&2; exit 1; }
  cp "$settings" "$settings.bak"
  jq -s '.[0] as $old | .[1].permissions as $new | $old
    | .permissions.deny = ((($old.permissions.deny // []) + $new.deny) | unique)
    | .permissions.ask = ((($old.permissions.ask // []) + $new.ask) | unique)' \
    "$settings.bak" "$here/plugin/settings.example.json" >"$settings.tmp" && mv "$settings.tmp" "$settings"
  echo "Updated $settings"
fi
cat <<MSG

Three steps left:
1. Verify that Docker on this machine isolates tests:
     $home/bin/dw selftest
2. In Claude Code, install the plugin and restart:
     /plugin marketplace add $here
     /plugin install dev-workflow@dev-workflow
3. In each repo you want to use it in, run in a terminal:
     $home/bin/dw init
   To type just "dw init": echo 'export PATH="$home/bin:\$PATH"' >> ~/.zshrc
MSG
