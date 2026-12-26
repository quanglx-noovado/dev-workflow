#!/bin/bash
# Check của repo Laravel. Tham số (nếu có) được chuyển cho php artisan test: dw check -- --filter=OrderTest
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

PHP_IMAGE="my-app-php:latest"   # image có đủ PHP extension của repo, thường là image dev của docker compose

dw_begin
dw_mount vendor
dw_db mysql mysql:8.4
# dw_redis redis:7-alpine
# Migration không chạy được từ đầu thì nạp schema (chỉ cấu trúc, không dữ liệu) và bỏ lệnh migrate bên dưới:
# dw_sql "$(dirname "$0")/schema.sql"
dw_env APP_ENV=testing APP_KEY="base64:$(head -c 32 /dev/urandom | base64)" DB_CONNECTION=mysql \
  CACHE_DRIVER=array CACHE_STORE=array SESSION_DRIVER=array QUEUE_CONNECTION=sync MAIL_MAILER=array

dw_run "$PHP_IMAGE" sh -c 'php artisan migrate --force && php artisan test "$@"' sh "$@"
