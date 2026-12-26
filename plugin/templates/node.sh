#!/bin/bash
# Check của repo Node hoặc frontend. Tham số (nếu có) được chuyển cho npm test: dw check -- login
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

NODE_IMAGE="node:22"   # khớp .nvmrc hoặc engines trong package.json

dw_begin
# node_modules trên macOS không dùng được trong container Linux nên cài riêng một lần cho mỗi lockfile.
# pnpm: dw_node_modules "$NODE_IMAGE" pnpm-lock.yaml corepack enable '&&' pnpm install --frozen-lockfile
dw_node_modules "$NODE_IMAGE" package-lock.json npm ci
dw_env CI=1

if [ $# -gt 0 ]; then
  dw_run "$NODE_IMAGE" npm test -- "$@"
else
  dw_run "$NODE_IMAGE" sh -c 'npm run --if-present lint && npm run --if-present build && npm test'
fi
