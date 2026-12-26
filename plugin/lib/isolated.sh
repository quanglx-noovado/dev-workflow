# Thư viện cho check.sh: chạy test trong container thuộc mạng Docker nội bộ, chỉ thấy DB tạm do nó tạo ra.
# check.sh gọi: dw_begin, rồi dw_db / dw_redis nếu cần, rồi dw_run <image> <lệnh...>. Xong thì tự dọn.
# Phải chạy được với bash 3.2.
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
  # gateway_mode "isolated" cắt luôn đường tới máy host; Docker cũ không có thì dùng mạng internal thường.
  docker network create --internal -o com.docker.network.bridge.gateway_mode_ipv4=isolated "$DW_ID" >/dev/null 2>&1 \
    || docker network create --internal "$DW_ID" >/dev/null || dw_die "không tạo được mạng cách ly, KHÔNG chạy test."
  [ "$(docker network inspect -f '{{.Internal}}' "$DW_ID")" = true ] || dw_die "mạng không cách ly, KHÔNG chạy test."
}

# Chụp lại code (file git đang theo dõi và file mới). File bị gitignore như .env hay config cache không đi theo,
# và test ghi gì cũng không đụng tới repo.
dw_begin() {
  command -v docker >/dev/null 2>&1 || dw_die "máy chưa cài Docker, KHÔNG chạy test."
  docker info >/dev/null 2>&1 || dw_die "Docker chưa bật, KHÔNG chạy test. Bật Docker rồi thử lại."
  DW_ROOT="${DW_REPO_ROOT:-$(git rev-parse --show-toplevel)}" || dw_die "không tìm thấy repo."
  trap dw_cleanup EXIT
  trap 'dw_cleanup; exit 130' INT TERM HUP
  DW_SNAPSHOT="$DW_HOME/tmp/$DW_ID"; mkdir -p "$DW_SNAPSHOT" || dw_die "không tạo được thư mục tạm."
  (
    cd "$DW_ROOT" && git ls-files -co --exclude-standard -z \
      | while IFS= read -r -d '' f; do if [ -f "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi; done \
      | COPYFILE_DISABLE=1 tar --null -T - -cf -
  ) | tar -xf - -C "$DW_SNAPSHOT" || dw_die "không chép được code."
  find "$DW_SNAPSHOT" \( -name .env -o -name '.env.local' -o -name '.env.*.local' \) -exec rm -f {} +
  # localhost chỉ là IPv4: test hay dựng server ở 127.0.0.1 rồi gọi qua "localhost", có thêm ::1 thì lỗi trả về bị sai.
  printf '127.0.0.1 localhost dw\n' >"$DW_SNAPSHOT/.dw-hosts"
  dw_network
}

# File đang sửa, file mới, và file trong các commit chưa có trên remote nào.
dw_changed_files() {
  ( cd "$DW_ROOT" || exit
    { git -c core.quotePath=false diff --name-only HEAD 2>/dev/null
      git -c core.quotePath=false ls-files --others --exclude-standard
      git -c core.quotePath=false log --name-only --format= HEAD --not --remotes 2>/dev/null
    } | sort -u | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done; true )
}

dw_image() { docker image inspect "$1" >/dev/null 2>&1 || docker pull "$1" || dw_die "không tải được image $1."; }

# Biến môi trường cho test: dw_env APP_ENV=testing CACHE_STORE=array
dw_env() { local e; for e in "$@"; do DW_ENV+=(-e "$e"); done; }

# Thư mục bị gitignore mà test cần, chỉ cho đọc: dw_mount vendor
dw_mount() {
  [ -d "$DW_ROOT/$1" ] || dw_die "thiếu thư mục $1 trong repo, hãy cài dependency trước."
  mkdir -p "$DW_SNAPSHOT/$1"
  DW_MOUNTS+=(-v "$DW_ROOT/$1:/work/$1:ro")
}

dw_service() { # tên-máy image docker-args...
  local alias=$1 image=$2; shift 2
  dw_image "$image"
  # shellcheck disable=SC2086
  docker run -d --name "$DW_ID-$alias" --label "dev-workflow=$DW_ID" --network "$DW_ID" --network-alias "$alias" \
    ${DW_DOCKER_ARGS:-} "$@" "$image" >/dev/null || dw_die "không chạy được $image."
}

dw_wait() { # tên-máy lệnh-kiểm...
  local alias=$1 i=0; shift
  while [ $i -lt 90 ]; do
    docker exec "$DW_ID-$alias" "$@" >/dev/null 2>&1 && return 0
    sleep 1; i=$((i + 1))
  done
  docker logs "$DW_ID-$alias" 2>&1 | tail -n 20
  dw_die "$alias không khởi động được, KHÔNG chạy test."
}

# DB tạm tên app_test, nằm trong RAM: dw_db mysql mysql:8.4 | dw_db postgres postgres:17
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
    *) dw_die "dw_db chỉ hỗ trợ mysql và postgres." ;;
  esac
  dw_env DB_HOST=db "DB_PORT=$port" DB_DATABASE=app_test DB_NAME=app_test DB_USERNAME=dw DB_USER=dw DB_PASSWORD=dw
}

# Nạp file SQL vào DB tạm, ví dụ schema không có dữ liệu: dw_sql "$DW_CONFIG/schema.sql"
dw_sql() {
  [ -f "$1" ] || dw_die "không có file $1."
  case "$DW_DB_KIND" in
    mysql) docker exec -i "$DW_ID-db" sh -c 'c=$(command -v mysql || command -v mariadb); "$c" -h127.0.0.1 -uroot -pdw app_test' <"$1" ;;
    postgres) docker exec -i "$DW_ID-db" sh -c 'PGPASSWORD=dw psql -v ON_ERROR_STOP=1 -q -h 127.0.0.1 -U dw app_test' <"$1" ;;
    *) dw_die "gọi dw_db trước dw_sql." ;;
  esac || dw_die "nạp $1 bị lỗi."
}

dw_redis() { dw_service redis "$1" && dw_wait redis redis-cli ping && dw_env REDIS_HOST=redis REDIS_PORT=6379; }

# Chạy lệnh trong container cách ly, thư mục làm việc là bản chụp code.
dw_run() {
  local image=$1; shift
  dw_image "$image"
  # shellcheck disable=SC2086
  docker run --rm --init --label "dev-workflow=$DW_ID" --network "$DW_ID" --entrypoint "" -u "$(id -u):$(id -g)" \
    --hostname dw -v "$DW_SNAPSHOT/.dw-hosts:/etc/hosts:ro" -v "$DW_SNAPSHOT:/work" -w /work -e HOME=/tmp ${DW_DOCKER_ARGS:-} \
    ${DW_MOUNTS[@]+"${DW_MOUNTS[@]}"} ${DW_ENV[@]+"${DW_ENV[@]}"} "$image" "$@"
}

# Dependency của Go: dùng cache trên máy (chỉ đọc) nếu có Go, không thì tải vào volume riêng theo go.sum.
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
        dw_die "không tải được dependency Go. Có module nội bộ thì cài Go trên máy rồi chạy go mod download trước."
      fi
      rm -rf "$DW_SNAPSHOT/.dw-mod"
    fi
    DW_MOUNTS+=(-v "$volume:/modcache:ro")
  fi
  dw_env GOMODCACHE=/modcache
}

# Cài dependency của Node vào volume riêng, dùng lại khi lockfile chưa đổi. Bước này có mạng nhưng chỉ thấy
# package.json và lockfile, không thấy code hay .env.
dw_node_modules() { # image lockfile lệnh-cài
  local image=$1 lock=$2 volume; shift 2
  [ -f "$DW_SNAPSHOT/$lock" ] || dw_die "thiếu $lock."
  dw_image "$image"
  volume="dw-node-$( (printf '%s\n' "$image" "$*"; cat "$DW_SNAPSHOT/package.json" "$DW_SNAPSHOT/$lock") | cksum | cut -d' ' -f1)"
  if ! docker volume inspect "$volume" >/dev/null 2>&1; then
    docker volume create "$volume" >/dev/null
    # shellcheck disable=SC2086
    if ! docker run --rm --label "dev-workflow=$DW_ID" --entrypoint "" -w /deps -v "$volume:/deps/node_modules" \
      -v "$DW_SNAPSHOT/package.json:/deps/package.json:ro" -v "$DW_SNAPSHOT/$lock:/deps/$lock:ro" \
      ${DW_DOCKER_ARGS:-} "$image" sh -c "$* && chmod -R a+rwX node_modules"; then
      docker volume rm "$volume" >/dev/null; dw_die "cài dependency bị lỗi."
    fi
  fi
  mkdir -p "$DW_SNAPSHOT/node_modules"
  DW_MOUNTS+=(-v "$volume:/work/node_modules")
}
