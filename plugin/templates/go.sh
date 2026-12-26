#!/bin/bash
# Check của repo Go. Tham số (nếu có) thay cho ./...: dw check -- -run TestOrder ./internal/order
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

GO_IMAGE="golang:1.25"   # khớp phiên bản trong go.mod

dw_begin
# Dependency lấy từ cache Go của máy, chỉ cho đọc. Thiếu thì chạy "go mod download" trên máy trước.
MODCACHE="$(go env GOMODCACHE 2>/dev/null || true)"
[ -d "$MODCACHE" ] || dw_die "không thấy cache Go trên máy, hãy chạy: go mod download"
DW_MOUNTS+=(-v "$MODCACHE:/modcache:ro"); dw_env GOMODCACHE=/modcache
dw_env GOFLAGS=-mod=readonly GOPROXY=off GOTOOLCHAIN=local
# Repo cần DB thì bỏ dấu # dòng dưới, rồi thêm tên biến mà repo dùng bằng dw_env:
# dw_db mysql mysql:8.4

[ $# -gt 0 ] || set -- ./...
dw_run "$GO_IMAGE" sh -c 'go vet ./... && go test "$@"' sh "$@"
