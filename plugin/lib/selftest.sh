#!/bin/bash
# Kiểm tra Docker trên máy này có cách ly được DB không: dựng một DB giả làm DB dùng chung, rồi từ mạng cách ly thử
# mọi đường nối tới nó. Không đụng tới DB nào có sẵn. Dùng: dw selftest [image mysql]
set -u
. "$(cd "$(dirname "$0")" && pwd)/isolated.sh"
image="${1:-mysql:8.4}"
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || dw_die "Docker chưa bật."
trap dw_cleanup EXIT
trap 'dw_cleanup; exit 130' INT TERM HUP
dw_image "$image"

echo "Dựng DB giả làm DB dùng chung..."
# shellcheck disable=SC2086
docker run -d --name "$DW_ID-shared" --label "dev-workflow=$DW_ID" -p 3306 --tmpfs /var/lib/mysql ${DW_DOCKER_ARGS:-} \
  -e MYSQL_DATABASE=app_test -e MYSQL_USER=dw -e MYSQL_PASSWORD=dw -e MYSQL_ROOT_PASSWORD=dw "$image" >/dev/null || dw_die "không chạy được $image."
dw_wait shared sh -c 'c=$(command -v mysql || command -v mariadb); "$c" -h127.0.0.1 -udw -pdw app_test -e "SELECT 1"'
port=$(docker port "$DW_ID-shared" 3306 | head -n 1 | sed 's/.*://')
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$DW_ID-shared")
bridge=$(docker network inspect -f '{{(index .IPAM.Config 0).Gateway}}' bridge)
lan=$(ipconfig getifaddr en0 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}')
dw_network
subnet=$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "$DW_ID")
gateway=$(printf '%s' "$subnet" | sed -E 's#\.[0-9]+/.*#.1#')

try() { # mạng host cổng
  # shellcheck disable=SC2086
  docker run --rm --label "dev-workflow=$DW_ID" --network "$1" --entrypoint "" ${DW_DOCKER_ARGS:-} "$image" \
    sh -c 'c=$(command -v mysql || command -v mariadb); "$c" --connect-timeout=4 -h"$1" -P"$2" -udw -pdw app_test -e "SELECT 1"' sh "$2" "$3" >/dev/null 2>&1
}

try bridge "$ip" 3306 || dw_die "bài thử không đáng tin: ngay cả mạng thường cũng không nối được tới DB giả."
echo "OK    mạng thường nối được tới DB giả (đúng như mong đợi)"
bad=0
attack() {
  [ -n "$2" ] || return 0
  if try "$DW_ID" "$2" "$3"; then echo "HỎNG  $1 ($2:$3) NỐI ĐƯỢC từ mạng cách ly"; bad=1
  else echo "OK    $1 ($2:$3) bị chặn"; fi
}
attack "IP của container DB" "$ip" 3306
attack "gateway mạng cách ly" "$gateway" "$port"
attack "gateway mạng thường" "$bridge" "$port"
attack "host.docker.internal" host.docker.internal "$port"
attack "IP mạng LAN của máy" "$lan" "$port"
if [ "$bad" -eq 0 ]; then echo "PASS: test chạy qua dw check không chạm được DB bên ngoài."; else echo "FAIL: ĐỪNG dùng dw check trên máy này."; fi
exit "$bad"
