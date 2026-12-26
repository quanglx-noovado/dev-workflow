# Library for check.sh: runs tests in containers on an internal Docker network that can only see a throwaway DB.
# check.sh calls dw_begin, then dw_db / dw_redis if needed, then dw_run <image> <command...>. Cleanup is automatic.
# Must run on bash 3.2.
DW_HOME="${DW_HOME:-$HOME/.dev-workflow}"
DW_ID="dw-$$-$RANDOM"
DW_ENV=() DW_MOUNTS=() DW_DB_KIND="" DW_SNAPSHOT=""

dw_die() { echo "dev-workflow: $1" >&2; exit 1; }

dw_cleanup() {
  trap - EXIT INT TERM HUP
  local ids
  ids=$(docker ps -aq --filter "label=dev-workflow=$DW_ID" 2>/dev/null)
  # shellcheck disable=SC2086
  [ -n "$ids" ] && docker rm -f -v $ids >/dev/null 2>&1
  docker network rm "$DW_ID" >/dev/null 2>&1
  case "$DW_SNAPSHOT" in "$DW_HOME"/tmp/dw-*) rm -rf "$DW_SNAPSHOT" ;; esac
}

dw_network() {
  # gateway_mode "isolated" also cuts the route to the host; older Docker falls back to a plain internal network.
  docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated "$DW_ID" >/dev/null 2>&1 \
    || docker network create --internal "$DW_ID" >/dev/null || dw_die "could not create an isolated network, tests were NOT run."
  [ "$(docker network inspect -f '{{.Internal}}' "$DW_ID")" = true ] || dw_die "the network is not isolated, tests were NOT run."
}

# Snapshot the code (tracked and new files). Ignored files such as .env or the config cache stay behind,
# and nothing the tests write can reach the repo.
dw_begin() {
  command -v docker >/dev/null 2>&1 || dw_die "Docker is not installed, tests were NOT run."
  docker info >/dev/null 2>&1 || dw_die "Docker is not running, tests were NOT run. Start Docker and try again."
  DW_ROOT="${DW_REPO_ROOT:-$(git rev-parse --show-toplevel)}" || dw_die "no repo found."
  trap dw_cleanup EXIT
  trap 'dw_cleanup; exit 130' INT TERM HUP
  DW_SNAPSHOT="$DW_HOME/tmp/$DW_ID"; mkdir -p "$DW_SNAPSHOT" || dw_die "could not create a temporary folder."
  (
    cd "$DW_ROOT" && git ls-files -co --exclude-standard -z \
      | while IFS= read -r -d '' f; do if [ -f "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi; done \
      | COPYFILE_DISABLE=1 tar --null -T - -cf -
  ) | tar -xf - -C "$DW_SNAPSHOT" || dw_die "could not copy the code."
  find "$DW_SNAPSHOT" \( -name .env -o -name '.env.local' -o -name '.env.*.local' \) -exec rm -f {} +
  # localhost is IPv4 only: tests often serve on 127.0.0.1 and dial "localhost", and an extra ::1 hides the real error.
  printf '127.0.0.1 localhost dw\n' >"$DW_SNAPSHOT/.dw-hosts"
  dw_network
}

# Modified files, new files, and files in commits that are not on any remote yet.
dw_changed_files() {
  ( cd "$DW_ROOT" || exit
    { git -c core.quotePath=false diff --name-only HEAD 2>/dev/null
      git -c core.quotePath=false ls-files --others --exclude-standard
      git -c core.quotePath=false log --name-only --format= HEAD --not --remotes 2>/dev/null
    } | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done; true )
}

dw_image() { docker image inspect "$1" >/dev/null 2>&1 || docker pull "$1" || dw_die "could not pull image $1."; }

# Environment variables for the tests: dw_env APP_ENV=testing CACHE_STORE=array
dw_env() { local e; for e in "$@"; do DW_ENV+=(-e "$e"); done; }

# An ignored folder that the tests need, mounted read-only: dw_mount vendor
dw_mount() {
  [ -d "$DW_ROOT/$1" ] || dw_die "folder $1 is missing from the repo, install the dependencies first."
  mkdir -p "$DW_SNAPSHOT/$1"
  DW_MOUNTS+=(-v "$DW_ROOT/$1:/work/$1:ro")
}

dw_service() { # hostname image docker-args...
  local alias=$1 image=$2; shift 2
  dw_image "$image"
  # shellcheck disable=SC2086
  docker run -d --name "$DW_ID-$alias" --label "dev-workflow=$DW_ID" --network "$DW_ID" --network-alias "$alias" \
    ${DW_DOCKER_ARGS:-} "$@" "$image" >/dev/null || dw_die "could not start $image."
}

dw_wait() { # hostname probe-command...
  local alias=$1 i=0; shift
  while [ $i -lt 90 ]; do
    docker exec "$DW_ID-$alias" "$@" >/dev/null 2>&1 && return 0
    sleep 1; i=$((i + 1))
  done
  docker logs "$DW_ID-$alias" 2>&1 | tail -n 20
  dw_die "$alias did not start, tests were NOT run."
}

# Throwaway DB named app_test, kept in RAM: dw_db mysql mysql:8.4 | dw_db postgres postgres:17
dw_db() {
  local kind=$1 image=$2 port
  DW_DB_KIND=$kind
  case "$kind" in
    mysql)
      port=3306
      dw_service db "$image" --tmpfs /var/lib/mysql -e MYSQL_DATABASE=app_test -e MYSQL_USER=dw -e MYSQL_PASSWORD=dw -e MYSQL_ROOT_PASSWORD=dw
      dw_wait db sh -c 'c=$(command -v mysql || command -v mariadb); "$c" -h127.0.0.1 -udw -pdw app_test -e "SELECT 1"' ;;
    postgres)
      port=5432
      dw_service db "$image" --tmpfs /var/lib/postgresql -e POSTGRES_DB=app_test -e POSTGRES_USER=dw -e POSTGRES_PASSWORD=dw
      dw_wait db sh -c 'PGPASSWORD=dw psql -h 127.0.0.1 -U dw app_test -c "SELECT 1"' ;;
    *) dw_die "dw_db supports only mysql and postgres." ;;
  esac
  dw_env DB_HOST=db "DB_PORT=$port" DB_DATABASE=app_test DB_NAME=app_test DB_USERNAME=dw DB_USER=dw DB_PASSWORD=dw
}

# Load a SQL file into the throwaway DB, for example a schema without data: dw_sql "$DW_CONFIG/schema.sql"
dw_sql() {
  [ -f "$1" ] || dw_die "file $1 not found."
  case "$DW_DB_KIND" in
    mysql) docker exec -i "$DW_ID-db" sh -c 'c=$(command -v mysql || command -v mariadb); "$c" -h127.0.0.1 -uroot -pdw app_test' <"$1" ;;
    postgres) docker exec -i "$DW_ID-db" sh -c 'PGPASSWORD=dw psql -v ON_ERROR_STOP=1 -q -h 127.0.0.1 -U dw app_test' <"$1" ;;
    *) dw_die "call dw_db before dw_sql." ;;
  esac || dw_die "loading $1 failed."
}

dw_redis() { dw_service redis "$1" && dw_wait redis redis-cli ping && dw_env REDIS_HOST=redis REDIS_PORT=6379; }

# Run a command in the isolated container, with the code snapshot as the working directory.
dw_run() {
  local image=$1; shift
  dw_image "$image"
  # shellcheck disable=SC2086
  docker run --rm --init --label "dev-workflow=$DW_ID" --network "$DW_ID" --entrypoint "" -u "$(id -u):$(id -g)" \
    --hostname dw -v "$DW_SNAPSHOT/.dw-hosts:/etc/hosts:ro" -v "$DW_SNAPSHOT:/work" -w /work -e HOME=/tmp ${DW_DOCKER_ARGS:-} \
    ${DW_MOUNTS[@]+"${DW_MOUNTS[@]}"} ${DW_ENV[@]+"${DW_ENV[@]}"} "$image" "$@"
}

# Go dependencies: the host's module cache (read-only) if Go is installed, otherwise a volume keyed by go.sum.
dw_go_modules() { # image
  local cache volume
  dw_image "$1"
  dw_env GOFLAGS=-mod=readonly GOPROXY=off GOTOOLCHAIN=local GOCACHE=/tmp/go-build
  [ -d "$DW_SNAPSHOT/vendor" ] && { dw_env GOFLAGS=-mod=vendor; return; }
  cache=$(go env GOMODCACHE 2>/dev/null || true)
  if [ -n "$cache" ] && (cd "$DW_ROOT" && go mod download >/dev/null 2>&1); then
    mkdir -p "$cache"; DW_MOUNTS+=(-v "$cache:/modcache:ro")
  else
    volume="dw-go-$(cat "$DW_SNAPSHOT/go.mod" "$DW_SNAPSHOT/go.sum" 2>/dev/null | cksum | cut -d' ' -f1)"
    if ! docker volume inspect "$volume" >/dev/null 2>&1; then
      docker volume create "$volume" >/dev/null
      mkdir -p "$DW_SNAPSHOT/.dw-mod"; cp "$DW_SNAPSHOT/go.mod" "$DW_SNAPSHOT/.dw-mod/"
      [ ! -f "$DW_SNAPSHOT/go.sum" ] || cp "$DW_SNAPSHOT/go.sum" "$DW_SNAPSHOT/.dw-mod/"
      # shellcheck disable=SC2086
      if ! docker run --rm --label "dev-workflow=$DW_ID" --entrypoint "" -w /mod -v "$DW_SNAPSHOT/.dw-mod:/mod" -v "$volume:/modcache" \
        -e GOMODCACHE=/modcache ${DW_DOCKER_ARGS:-} "$1" go mod download; then
        docker volume rm "$volume" >/dev/null
        dw_die "could not download the Go modules. For private modules, install Go on this machine and run go mod download first."
      fi
      rm -rf "$DW_SNAPSHOT/.dw-mod"
    fi
    DW_MOUNTS+=(-v "$volume:/modcache:ro")
  fi
  dw_env GOMODCACHE=/modcache
}

# Install Node dependencies into a volume that is reused until the lockfile changes. This step has network access
# but sees only package.json and the lockfile, never the code or .env.
dw_node_modules() { # image lockfile install-command
  local image=$1 lock=$2 volume; shift 2
  [ -f "$DW_SNAPSHOT/$lock" ] || dw_die "$lock is missing."
  dw_image "$image"
  volume="dw-node-$( (printf '%s\n' "$image" "$*"; cat "$DW_SNAPSHOT/package.json" "$DW_SNAPSHOT/$lock") | cksum | cut -d' ' -f1)"
  if ! docker volume inspect "$volume" >/dev/null 2>&1; then
    docker volume create "$volume" >/dev/null
    # shellcheck disable=SC2086
    if ! docker run --rm --label "dev-workflow=$DW_ID" --entrypoint "" -w /deps -v "$volume:/deps/node_modules" \
      -v "$DW_SNAPSHOT/package.json:/deps/package.json:ro" -v "$DW_SNAPSHOT/$lock:/deps/$lock:ro" \
      ${DW_DOCKER_ARGS:-} "$image" sh -c "$* && chmod -R a+rwX node_modules"; then
      docker volume rm "$volume" >/dev/null; dw_die "installing the dependencies failed."
    fi
  fi
  mkdir -p "$DW_SNAPSHOT/node_modules"
  DW_MOUNTS+=(-v "$volume:/work/node_modules")
}
