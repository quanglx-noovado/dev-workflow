#!/bin/bash
# Check của repo Go: build và test trong container không có mạng ngoài.
# Test nối DB thật sẽ fail; ghi package của nó vào known-failing.txt để bỏ qua. Chạy một phần: dw check -- -run TestOrder ./internal/order
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

GO_IMAGE="golang:1.25"
KNOWN_FAILING="$(dirname "$0")/known-failing.txt"   # package hỏng từ trước, mỗi dòng một package

dw_begin
dw_go_modules "$GO_IMAGE"
# Repo tự tạo được mọi bảng bằng migration của nó thì có thể dùng DB tạm, rồi thêm tên biến mà repo dùng bằng dw_env:
# dw_db mysql mysql:8.4

if [ $# -gt 0 ]; then dw_run "$GO_IMAGE" go test "$@"; exit; fi
if [ -f "$KNOWN_FAILING" ]; then cp "$KNOWN_FAILING" "$DW_SNAPSHOT/.dw-known"; else : >"$DW_SNAPSHOT/.dw-known"; fi
dw_run "$GO_IMAGE" sh -c '
  echo "== Build"
  go build ./... || exit 1
  go list ./... >/tmp/all || exit 1
  grep -vxFf .dw-known /tmp/all >/tmp/run
  echo "== Test"
  [ -s /tmp/run ] || { echo "Không còn package nào để test."; exit 0; }
  xargs go test </tmp/run >/tmp/out 2>&1 && ok=true || ok=false
  grep -v "no test files" /tmp/out | tail -n 80
  awk "/^FAIL\t/ { print \"--- FAIL \" \$2 }" /tmp/out
  echo "Đã chạy $(grep -c . /tmp/run) package, bỏ qua $(grep -c . .dw-known) package hỏng từ trước."
  [ "$ok" = true ]
'
