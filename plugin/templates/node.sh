#!/bin/bash
# Check for a Node or frontend repo: lint, build, test (scripts missing from package.json are skipped).
# Partial run: dw check -- login
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

NODE_IMAGE="node:22"
LOCKFILE=package-lock.json
CHECK_LINT=true
CHECK_BUILD=true
CHECK_TEST=true

dw_begin
# node_modules from macOS does not work in a Linux container, so it is installed separately, once per lockfile.
case "$LOCKFILE" in
  pnpm-lock.yaml) install="export COREPACK_ENABLE_DOWNLOAD_PROMPT=0; corepack enable && pnpm install --frozen-lockfile" ;;
  yarn.lock) install="export COREPACK_ENABLE_DOWNLOAD_PROMPT=0; corepack enable && yarn install --frozen-lockfile" ;;
  *) install="npm ci" ;;
esac
dw_node_modules "$NODE_IMAGE" "$LOCKFILE" "$install"
dw_env CI=1 "CHECK_LINT=$CHECK_LINT" "CHECK_BUILD=$CHECK_BUILD" "CHECK_TEST=$CHECK_TEST"

if [ $# -gt 0 ]; then dw_run "$NODE_IMAGE" npm test -- "$@"; exit; fi
dw_run "$NODE_IMAGE" sh -c '
  step() { # name script enabled
    [ "$3" = true ] || return 0
    node -e "const s=(require(\"./package.json\").scripts||{})[process.argv[1]]; process.exit(s && !/no test specified/.test(s) ? 0 : 1)" "$2" || return 0
    echo "== $1"; npm run "$2" || exit 1
  }
  step Lint lint "$CHECK_LINT"
  step Build build "$CHECK_BUILD"
  step Test test "$CHECK_TEST"
'
