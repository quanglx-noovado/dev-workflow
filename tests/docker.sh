#!/bin/bash
# Bài thử với Docker thật: DB giả làm DB dùng chung có 500 dòng, test luôn TRUNCATE. Chỉ cần một image MySQL.
# Dùng: tests/docker.sh [image mysql]
cd "$(dirname "$0")/.." || exit 1
image="${1:-mysql:8.4}"; root=$PWD; dw="$root/plugin/bin/dw"; args="${DW_DOCKER_ARGS:-}"
work="$HOME/.dw-test-$$"; mkdir -p "$work"; export DW_HOME="$work/.dev-workflow"
mkdir -p "$DW_HOME/lib"; cp plugin/lib/*.sh "$DW_HOME/lib/"
shared="dw-test-shared-$$"
trap 'docker rm -f -v "$shared" >/dev/null 2>&1; rm -rf "$work"' EXIT
ok=0; bad=0
is() { if [ "$2" = "$3" ]; then ok=$((ok + 1)); echo "OK   $1"; else bad=$((bad + 1)); echo "SAI  $1 (mong đợi '$2', nhận được '$3')"; fi; }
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
# Giống Laravel: biến môi trường thật thắng .env, test reset bảng trước khi chạy.
if [ -f .env ]; then echo "THAY .env"; while IFS='=' read -r k v; do eval "[ -n \"\${$k:-}\" ] || export $k='$v'"; done <.env; fi
echo rac >ghi-thu.txt
c=$(command -v mysql || command -v mariadb)
"$c" --connect-timeout=4 -N -h"${FORCE_HOST:-$DB_HOST}" -P"$DB_PORT" -u"$DB_USERNAME" -p"$DB_PASSWORD" "$DB_DATABASE" \
  -e 'CREATE TABLE IF NOT EXISTS users(id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50)); TRUNCATE users;' && echo "TEST OK tren $DB_HOST"
T
git -C "$r" add . && git -C "$r" -c user.name=t -c user.email=t@t commit -qm init
conf=$(cd "$r" && "$dw" path); mkdir -p "$conf"
check() { printf 'set -euo pipefail\n. "$DW_HOME/lib/isolated.sh"\ndw_begin\ndw_db mysql "%s"\n%s\ndw_run "%s" sh test.sh\n' "$image" "$1" "$image" >"$conf/check.sh"; }
left() { docker ps -aq --filter label=dev-workflow | wc -l | tr -d ' '; }

seed; is "DB chung có dữ liệu" 500 "$(rows)"
docker run --rm $args --entrypoint "" -v "$r:/work" -w /work "$image" sh test.sh >/dev/null 2>&1
is "đối chứng: chạy test trực tiếp thì DB chung mất dữ liệu" 0 "$(rows)"
rm -f "$r/ghi-thu.txt"; seed

check ''; out=$(cd "$r" && "$dw" check); is "dw check pass với DB tạm" 0 $?
is "test chạy trên DB tạm" 1 "$(echo "$out" | grep -c 'TEST OK tren db')"
is "container không thấy .env" 0 "$(echo "$out" | grep -c 'THAY .env')"
is "DB chung còn nguyên" 500 "$(rows)"
is "repo vẫn sạch" "" "$(git -C "$r" status --porcelain)"
is "không để lại container" 0 "$(left)"

check "dw_env FORCE_HOST=$ip"; (cd "$r" && "$dw" check >/dev/null 2>&1); is "test ghi cứng DB chung thì fail" 1 $?
is "DB chung còn nguyên" 500 "$(rows)"

check ''; out=$(cd "$r" && DOCKER_HOST=tcp://127.0.0.1:1 "$dw" check --force 2>&1); is "Docker tắt thì fail" 1 $?
is "Docker tắt thì không chạy test" 0 "$(echo "$out" | grep -c 'TEST OK')"

check 'dw_run "'"$image"'" sleep 60'; (cd "$r" && DW_TIMEOUT=12 "$dw" check --force >/dev/null 2>&1); is "quá giờ thì dừng" 124 $?
sleep 2; is "quá giờ vẫn dọn container" 0 "$(left)"
is "dọn mạng cách ly" 0 "$(docker network ls -q --filter name=dw- | wc -l | tr -d ' ')"
is "dọn bản chụp code" 0 "$(ls "$DW_HOME/tmp" | wc -l | tr -d ' ')"
is "DB chung còn nguyên" 500 "$(rows)"

echo; echo "Đúng: $ok. Sai: $bad."; [ "$bad" -eq 0 ]
