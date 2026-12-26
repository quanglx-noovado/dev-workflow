#!/bin/bash
# Verify that Docker on this machine really isolates databases: start a DB that plays the shared one, then try every
# route to it from the isolated network. No existing DB is touched. Usage: dw selftest [mysql image]
set -u
. "$(cd "$(dirname "$0")" && pwd)/isolated.sh"
image="${1:-mysql:8.4}"
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || dw_die "Docker is not running."
trap dw_cleanup EXIT
trap 'dw_cleanup; exit 130' INT TERM HUP
dw_image "$image"

echo "Starting a DB that plays the shared one..."
# shellcheck disable=SC2086
docker run -d --name "$DW_ID-shared" --label "dev-workflow=$DW_ID" -p 3306 --tmpfs /var/lib/mysql ${DW_DOCKER_ARGS:-} \
  -e MYSQL_DATABASE=app_test -e MYSQL_USER=dw -e MYSQL_PASSWORD=dw -e MYSQL_ROOT_PASSWORD=dw "$image" >/dev/null || dw_die "could not start $image."
dw_wait shared sh -c 'c=$(command -v mysql || command -v mariadb); "$c" -h127.0.0.1 -udw -pdw app_test -e "SELECT 1"'
port=$(docker port "$DW_ID-shared" 3306 | head -n 1 | sed 's/.*://')
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$DW_ID-shared")
bridge=$(docker network inspect -f '{{(index .IPAM.Config 0).Gateway}}' bridge)
lan=$(ipconfig getifaddr en0 2>/dev/null || hostname -I 2>/dev/null | awk '{print $1}')
dw_network
subnet=$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "$DW_ID")
gateway=$(printf '%s' "$subnet" | sed -E 's#\.[0-9]+/.*#.1#')

try() { # network host port
  # shellcheck disable=SC2086
  docker run --rm --label "dev-workflow=$DW_ID" --network "$1" --entrypoint "" ${DW_DOCKER_ARGS:-} "$image" \
    sh -c 'c=$(command -v mysql || command -v mariadb); "$c" --connect-timeout=4 -h"$1" -P"$2" -udw -pdw app_test -e "SELECT 1"' sh "$2" "$3" >/dev/null 2>&1
}

try bridge "$ip" 3306 || dw_die "the test is not reliable: even a normal network cannot reach the DB."
echo "OK    a normal network reaches the DB (as expected)"
bad=0
attack() {
  [ -n "$2" ] || return 0
  if try "$DW_ID" "$2" "$3"; then echo "BAD   $1 ($2:$3) IS REACHABLE from the isolated network"; bad=1
  else echo "OK    $1 ($2:$3) is blocked"; fi
}
attack "DB container IP" "$ip" 3306
attack "isolated network gateway" "$gateway" "$port"
attack "default network gateway" "$bridge" "$port"
attack "host.docker.internal" host.docker.internal "$port"
attack "host LAN IP" "$lan" "$port"
if [ "$bad" -eq 0 ]; then echo "PASS: tests run through dw check cannot reach outside databases."; else echo "FAIL: do NOT use dw check on this machine."; fi
exit "$bad"
