#!/bin/bash
# Real Docker test: a DB that plays the shared one has 500 rows, and the test always TRUNCATEs. Needs only a MySQL image.
# Usage: tests/docker.sh [mysql image]
cd "$(dirname "$0")/.." || exit 1
image="${1:-mysql:8.4}"; root=$PWD; dw="$root/plugin/bin/dw"; args="${DW_DOCKER_ARGS:-}"
work="$HOME/.dw-test-$$"; mkdir -p "$work"; export DW_HOME="$work/.dev-workflow"
mkdir -p "$DW_HOME/lib"; cp plugin/lib/*.sh "$DW_HOME/lib/"
shared="dw-test-shared-$$"
trap 'docker rm -f -v "$shared" >/dev/null 2>&1; rm -rf "$work"' EXIT
ok=0; bad=0
is() { if [ "$2" = "$3" ]; then ok=$((ok + 1)); echo "OK   $1"; else bad=$((bad + 1)); echo "BAD  $1 (expected '$2', got '$3')"; fi; }
SQL='c=$(command -v mysql || command -v mariadb); "$c" -N -h127.0.0.1 -udw -pdw app_test'
rows() { docker exec "$shared" sh -c "$SQL -e 'SELECT COUNT(*) FROM users'" 2>/dev/null; }
seed() { { echo 'CREATE TABLE IF NOT EXISTS users(id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50)); TRUNCATE users;'
  i=0; while [ $i -lt 500 ]; do echo "INSERT INTO users(name) VALUES('u$i');"; i=$((i + 1)); done; } | docker exec -i "$shared" sh -c "$SQL" 2>/dev/null; }

docker run -d --name "$shared" -p 3306 --tmpfs /var/lib/mysql $args -e MYSQL_DATABASE=app_test -e MYSQL_USER=dw -e MYSQL_PASSWORD=dw \
  -e MYSQL_ROOT_PASSWORD=dw "$image" >/dev/null || exit 1
i=0; until docker exec "$shared" sh -c "$SQL -e 'SELECT 1'" >/dev/null 2>&1 || [ $i -ge 90 ]; do sleep 1; i=$((i + 1)); done
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$shared")

r="$work/shop"; git init -q "$r"; r=$(cd "$r" && pwd -P); echo .env >"$r/.gitignore"
printf 'DB_HOST=%s\nDB_PORT=3306\nDB_DATABASE=app_test\nDB_USERNAME=dw\nDB_PASSWORD=dw\n' "$ip" >"$r/.env"
cat >"$r/test.sh" <<'T'
# Like Laravel: real environment variables win over .env, and the test resets its tables first.
if [ -f .env ]; then echo "SAW .env"; while IFS='=' read -r k v; do eval "[ -n \"\${$k:-}\" ] || export $k='$v'"; done <.env; fi
echo junk >written-by-test.txt
c=$(command -v mysql || command -v mariadb)
"$c" --connect-timeout=4 -N -h"${FORCE_HOST:-$DB_HOST}" -P"$DB_PORT" -u"$DB_USERNAME" -p"$DB_PASSWORD" "$DB_DATABASE" \
  -e 'CREATE TABLE IF NOT EXISTS users(id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50)); TRUNCATE users;' && echo "TEST OK on $DB_HOST"
T
git -C "$r" add . && git -C "$r" -c user.name=t -c user.email=t@t commit -qm init
conf=$(cd "$r" && "$dw" path); mkdir -p "$conf"
check() { printf 'set -euo pipefail\n. "$DW_HOME/lib/isolated.sh"\ndw_begin\ndw_db mysql "%s"\n%s\ndw_run "%s" sh test.sh\n' "$image" "$1" "$image" >"$conf/check.sh"; }
left() { docker ps -aq --filter label=dev-workflow | wc -l | tr -d ' '; }

seed; is "the shared DB has data" 500 "$(rows)"
docker run --rm $args --entrypoint "" -v "$r:/work" -w /work "$image" sh test.sh >/dev/null 2>&1
is "control: running the test directly wipes the shared DB" 0 "$(rows)"
rm -f "$r/written-by-test.txt"; seed

check ''; out=$(cd "$r" && "$dw" check); is "dw check passes with a throwaway DB" 0 $?
is "the test ran on the throwaway DB" 1 "$(echo "$out" | grep -c 'TEST OK on db')"
is "the container does not see .env" 0 "$(echo "$out" | grep -c 'SAW .env')"
is "the shared DB is intact" 500 "$(rows)"
is "the repo is still clean" "" "$(git -C "$r" status --porcelain)"
is "no container left behind" 0 "$(left)"

check "dw_env FORCE_HOST=$ip"; (cd "$r" && "$dw" check >/dev/null 2>&1); is "a test hard-coded to the shared DB fails" 1 $?
is "the shared DB is intact" 500 "$(rows)"

check ''; out=$(cd "$r" && DOCKER_HOST=tcp://127.0.0.1:1 "$dw" check --force 2>&1); is "fails when Docker is off" 1 $?
is "runs no test when Docker is off" 0 "$(echo "$out" | grep -c 'TEST OK')"

check 'dw_run "'"$image"'" sleep 60'; (cd "$r" && DW_TIMEOUT=12 "$dw" check --force >/dev/null 2>&1); is "stops on timeout" 124 $?
sleep 2; is "containers are removed after a timeout" 0 "$(left)"
is "the isolated network is removed" 0 "$(docker network ls -q --filter name=dw- | wc -l | tr -d ' ')"
is "the code snapshot is removed" 0 "$(ls "$DW_HOME/tmp" | wc -l | tr -d ' ')"
is "the shared DB is intact" 500 "$(rows)"

echo; echo "OK: $ok. Bad: $bad."; [ "$bad" -eq 0 ]
