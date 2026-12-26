#!/bin/bash
# Check for a Go repo: build and test in a container without outside network access.
# Tests that need a real DB will fail; list their package in known-failing.txt to skip it. Partial run: dw check -- -run TestOrder ./internal/order
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

GO_IMAGE="golang:1.25"
KNOWN_FAILING="$(dirname "$0")/known-failing.txt"   # already broken packages, one per line

dw_begin
dw_go_modules "$GO_IMAGE"
# A repo that can create all its tables with its own migrations may use a throwaway DB. Add the variable names it reads with dw_env:
# dw_db mysql mysql:8.4

if [ $# -gt 0 ]; then dw_run "$GO_IMAGE" go test "$@"; exit; fi
if [ -f "$KNOWN_FAILING" ]; then cp "$KNOWN_FAILING" "$DW_SNAPSHOT/.dw-known"; else : >"$DW_SNAPSHOT/.dw-known"; fi
dw_run "$GO_IMAGE" sh -c '
  echo "== Build"
  go build ./... || exit 1
  go list ./... >/tmp/all || exit 1
  grep -vxFf .dw-known /tmp/all >/tmp/run
  echo "== Test"
  [ -s /tmp/run ] || { echo "No packages left to test."; exit 0; }
  xargs go test </tmp/run >/tmp/out 2>&1 && ok=true || ok=false
  grep -v "no test files" /tmp/out | tail -n 80
  awk "/^FAIL\t/ { print \"--- FAIL \" \$2 }" /tmp/out
  echo "Ran $(grep -c . /tmp/run) package(s), skipped $(grep -c . .dw-known) known failing."
  [ "$ok" = true ]
'
