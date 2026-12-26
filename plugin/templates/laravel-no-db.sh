#!/bin/bash
# Light check for a Laravel repo that shares its DB with other services: no DB is created, so it never goes stale with the schema.
# Checks: PHP syntax, the app boots and loads every route, plain tests (use PHPUnit\Framework\TestCase).
# "Plain" is judged by the parent class: a test that still connects to a DB will fail, because there is none here.
# NOT checked: queries, column names, data. Try those on your dev environment.
# Partial run: dw check -- tests/Unit/PriceTest.php
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

PHP_IMAGE="my-app-php:latest"   # an image with every PHP extension the repo needs
CHECK_ROUTES=true               # false if the app cannot load its routes without a DB or real config
KNOWN_FAILING="$(dirname "$0")/known-failing.txt"   # already broken tests to skip, one path per line

dw_begin
dw_mount vendor
dw_env APP_ENV=testing APP_KEY="base64:$(head -c 32 /dev/urandom | base64)" LOG_CHANNEL=stderr \
  CACHE_DRIVER=array CACHE_STORE=array SESSION_DRIVER=array QUEUE_CONNECTION=sync MAIL_MAILER=array
# Variables the app needs a non-empty value for: add fake values here, for example: dw_env MINIO_ENDPOINT=http://minio.invalid

if [ $# -gt 0 ]; then
  dw_run "$PHP_IMAGE" php vendor/bin/phpunit --bootstrap vendor/autoload.php "$@"
  exit
fi

dw_env "CHECK_ROUTES=$CHECK_ROUTES"
if [ -f "$KNOWN_FAILING" ]; then cp "$KNOWN_FAILING" "$DW_SNAPSHOT/.dw-known"; else : >"$DW_SNAPSHOT/.dw-known"; fi
dw_changed_files | grep 'Test\.php$' >"$DW_SNAPSHOT/.dw-changed" || true
cat >"$DW_SNAPSHOT/.dw-check.sh" <<'CHECK'
# The snapshot's .env: .env.example plus every variable the code reads without a default (left empty).
# No real values here; variables set with dw_env take precedence.
if [ -f .env.example ]; then cp .env.example .env; echo >>.env; else : >.env; fi
grep -rhoE --include='*.php' --exclude-dir=vendor --exclude-dir=node_modules --exclude-dir=tests \
  "\benv\( *['\"][A-Za-z0-9_]+['\"] *\)" . | sed -E "s/.*['\"]([A-Za-z0-9_]+)['\"].*/\1/" | sort -u \
  | while read -r key; do grep -qE "^(export +)?$key *=" .env || echo "$key=" >>.env; done

echo "== Syntax"
find . \( -path ./vendor -o -path ./node_modules -o -path ./storage \) -prune -o -name '*.php' ! -name '*.blade.php' -print0 \
  | xargs -0 -r -n 1 -P 8 sh -c 'out=$(php -l "$1" 2>&1) || { echo "$out"; exit 1; }' _ || exit 1

if [ "$CHECK_ROUTES" = true ]; then
  echo "== App boots, routes load"
  php artisan route:list >/tmp/routes 2>&1 || { grep -v '^#[0-9]' /tmp/routes | cut -c 1-400 | tail -n 25; exit 1; }
fi

echo "== Plain tests (Laravel is not booted)"
grep -rlE --include='*Test.php' '^use PHPUnit.Framework.TestCase;' tests | sort | grep -vxFf .dw-known >/tmp/run
bad=0; count=0
for f in $(cat /tmp/run); do
  count=$((count + 1))
  php vendor/bin/phpunit --bootstrap vendor/autoload.php "$f" >/tmp/out 2>&1 || { bad=$((bad + 1)); echo "--- FAIL $f"; tail -n 40 /tmp/out; }
done
echo "Ran $count test file(s), $bad failed, skipped $(grep -c . .dw-known) known failing. Other tests were not run."
grep -vxFf /tmp/run .dw-changed | while IFS= read -r f; do
  if grep -qxF "$f" .dw-known; then why="listed in known-failing.txt"; else why="needs Laravel or a DB"; fi
  echo "WARNING: $f changed but was NOT run ($why)"
done
[ "$bad" -eq 0 ]
CHECK
dw_run "$PHP_IMAGE" sh .dw-check.sh
