#!/bin/bash
# Check for a Laravel repo. Arguments, if any, go to php artisan test: dw check -- --filter=OrderTest
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

PHP_IMAGE="my-app-php:latest"   # an image with every PHP extension the repo needs, usually the docker compose dev image

dw_begin
dw_mount vendor
dw_db mysql mysql:8.4
# dw_redis redis:7-alpine
# If the migrations cannot run from scratch, load a schema (structure only, no data) and remove the migrate command below:
# dw_sql "$(dirname "$0")/schema.sql"
dw_env APP_ENV=testing APP_KEY="base64:$(head -c 32 /dev/urandom | base64)" DB_CONNECTION=mysql \
  CACHE_DRIVER=array CACHE_STORE=array SESSION_DRIVER=array QUEUE_CONNECTION=sync MAIL_MAILER=array

dw_run "$PHP_IMAGE" sh -c 'php artisan migrate --force && php artisan test "$@"' sh "$@"
