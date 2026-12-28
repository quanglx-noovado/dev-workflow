#!/bin/bash
# PreToolUse(Bash, Edit, Write): remember which repos this session touches, and block commands that run tests directly.
# Guards against mistakes only: a script that runs tests internally is not detected.
here=$(cd "$(dirname "$0")" && pwd)

block() { echo "dev-workflow: $1" >&2; exit 2; }

for tool in jq perl git; do
  command -v "$tool" >/dev/null 2>&1 || block "'$tool' is missing, so the command cannot be checked for safety. Ask the user to install it (macOS: brew install $tool)."
done
. "$here/../lib/core.sh" || block "cannot read lib/core.sh."

input=$(cat)
printf '%s' "$input" | jq -e 'type == "object"' >/dev/null 2>&1 || block "cannot read the hook input."
field() { printf '%s' "$input" | jq -r "$1 // \"\""; }

session=$(field .session_id | tr -c 'A-Za-z0-9_\n-' '_')
target=$(field '.tool_input.file_path // .tool_input.notebook_path')
if [ -n "$target" ]; then dir=$(dirname "$target"); else dir=$(field .cwd); fi
while [ -n "$dir" ] && [ ! -d "$dir" ] && [ "$dir" != / ] && [ "$dir" != . ]; do dir=$(dirname "$dir"); done
if [ -n "$session" ] && [ -d "$dir" ]; then
  dw_track "$session" "$dir" || block "cannot write to $DW_HOME/state."
fi

OWNED="check.sh, known-failing.txt and the installed files in $DW_HOME belong to the user. Write your proposal to check.sh.proposed and ask them to review and apply it."
if [ "$(field .tool_name)" != Bash ]; then
  case "$target" in "$DW_HOME"/repos/*/check.sh | "$DW_HOME"/repos/*/known-failing.txt | "$DW_HOME"/lib/* | "$DW_HOME"/bin/*) block "$OWNED" ;; esac
  exit 0
fi
command=$(field .tool_input.command)
# Shell commands that overwrite check.sh, when they mention the config folder or run inside it.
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
  1) [ "$found" = "dw init" ] && block "dw init decides what the check covers and which tests are skipped, so the user runs it in a terminal. Ask them to."
     case "$found" in "db: "*) block "this command changes the schema or data of whatever DB the app is connected to (${found#db: }), which may be a shared one.
Ask the user to run it in a terminal, and say which DB it should run on. Do not look for another command to get around this." ;; esac
     block "this command runs tests directly ($found) and could wipe a shared DB.
Run 'dw check' to test in isolation. For a single test: 'dw check -- <test runner args>'.
If the repo has no check, ask the user to run 'dw init' in a terminal. Do not look for another command to get around this." ;;
  *) block "the command could not be parsed." ;;
esac
