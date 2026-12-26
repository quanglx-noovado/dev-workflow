# dw init: tạo check cho repo hiện tại, chạy thử và tự chỉnh tới khi pass. Người dùng tự chạy ở terminal.
# Được bin/dw nạp vào, sau core.sh. Phải chạy được với bash 3.2.

say() { printf '%s\n' "$*"; }
die() { printf 'dw init: %s\n' "$*" >&2; exit 1; }
ask() { # câu hỏi mặc-định(y|n)
  local answer hint="[y/N]"
  [ "$ASSUME_YES" = true ] && return 0
  [ "$2" = y ] && hint="[Y/n]"
  printf '%s %s ' "$1" "$hint"
  read -r answer || answer=n
  case "${answer:-$2}" in y | Y | yes) return 0 ;; *) return 1 ;; esac
}
set_var() { # tên giá-trị: đổi dòng TÊN=... trong check.sh
  awk -v k="$1" -v v="$2" 'index($0, k "=") == 1 { print k "=" v; next } { print }' "$CHECK" >"$CHECK.tmp" && mv "$CHECK.tmp" "$CHECK"
}

detect() {
  if [ -f "$root/artisan" ] && [ -f "$root/composer.json" ]; then echo laravel
  elif [ -f "$root/go.mod" ]; then echo go
  elif [ -f "$root/package.json" ]; then echo node
  fi
}

# --- PHP: phiên bản và image
php_version() { # in "8.3 nguồn"
  local v
  v=$(jq -r '.config.platform.php // ""' "$root/composer.json" | grep -oE '^[0-9]+\.[0-9]+')
  [ -n "$v" ] && { echo "$v composer.json"; return; }
  v=$(grep -hiE '^FROM ' "$root"/Dockerfile* 2>/dev/null | grep -oiE 'php[:_-]?[78]\.?[0-9]' | head -n 1 | tr -cd '0-9')
  [ -n "$v" ] && { echo "${v%?}.${v#?} Dockerfile"; return; }
  v=$(jq -r '.require.php // ""' "$root/composer.json" | grep -oE '[78]\.[0-9]+' | sort -t. -k1,1n -k2,2n | tail -n 1)
  [ -n "$v" ] && echo "$v composer.json"
}
php_extensions() { # extension mà package trong composer.lock đòi
  jq -r '(.platform, ((.packages // []) + (."packages-dev" // []) | .[] | .require)) // {} | keys[] | strings | select(startswith("ext-"))' "$root/composer.lock" \
    | sed 's/^ext-//' | tr 'A-Z' 'a-z' | sort -u
}
# shellcheck disable=SC2086
php_in() { docker run --rm --network none --entrypoint php ${DW_DOCKER_ARGS:-} "$@" 2>/dev/null; }
php_missing() { # image: in các extension còn thiếu
  php_in "$1" -m | tr 'A-Z' 'a-z' | sort -u >"$TMP/have"
  { php_extensions; echo pdo_mysql; } | sort -u | grep -vxFf "$TMP/have" | grep -vx 'zend-opcache'
}
php_image() { # phiên-bản: đặt IMAGE
  local want=$1 i got exts builtin
  for i in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -v '<none>' | grep -iE '(^|[^a-z])(php|laradock|laravel|sail)' | awk '{ first = /^dw-php/ ? 0 : 1; print first, $0 }' | sort -s -k1,1n | cut -d' ' -f2); do
    got=$(php_in "$i" -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')
    [ "$got" = "$want" ] || continue
    [ -z "$(php_missing "$i")" ] && { IMAGE=$i; say "Image: $i (có sẵn trên máy)"; return; }
  done
  say "Chưa có image PHP $want đủ extension, build một cái riêng để test (vài phút, chỉ một lần)..."
  docker pull -q "php:$want-cli" >/dev/null || die "không tải được php:$want-cli."
  builtin=$(php_in "php:$want-cli" -m | tr 'A-Z' 'a-z' | sort -u)
  exts=$({ php_extensions; printf '%s\n' pdo_mysql redis gd zip bcmath intl pcntl exif; } | sort -u \
    | { printf '%s\n' "$builtin" >"$TMP/have"; grep -vxFf "$TMP/have"; } | grep -vx 'zend-opcache' | tr '\n' ' ')
  IMAGE="dw-php$(printf '%s' "$want" | tr -d .):$(printf '%s' "$exts" | dw_sum)"
  mkdir -p "$TMP/image"
  cat >"$TMP/image/Dockerfile" <<DOCKER
FROM php:$want-cli
COPY --from=mlocati/php-extension-installer /usr/bin/install-php-extensions /usr/local/bin/
RUN install-php-extensions $exts
RUN echo 'memory_limit=1G' > /usr/local/etc/php/conf.d/zz-dw.ini
ENV OTEL_SDK_DISABLED=true
DOCKER
  say "Extension: $exts"
  docker build -t "$IMAGE" "$TMP/image" || die "build image bị lỗi, xem ở trên."
  say "Image: $IMAGE (vừa build)"
}

node_lock() { local f; for f in package-lock.json pnpm-lock.yaml yarn.lock; do [ -f "$root/$f" ] && { echo "$f"; return; }; done; }

# Chưa xong mà thoát (fail, trả lời không, Ctrl+C) thì không để lại check dở; có check cũ thì trả lại.
finish() {
  [ "$DONE" = true ] || {
    [ "$STARTED" = true ] && [ -f "$CHECK" ] && mv "$CHECK" "$CHECK.off"
    if [ "$REPLACED" = true ]; then
      mv "$CHECK.bak" "$CHECK"; rm -f "$KNOWN"
      [ -f "$KNOWN.bak" ] && mv "$KNOWN.bak" "$KNOWN"
      say "Check cũ của repo được giữ nguyên."
    fi
  }
  rm -rf "$TMP"
}

dw_init() {
  ASSUME_YES=false; local with_db=false php="" kind src v lock conf st try last fails dirty default notes=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes | -y) ASSUME_YES=true ;;
      --db) with_db=true ;;
      --php) shift; php=${1:-} ;;
      *) die "không hiểu '$1'. Dùng: dw init [--php 8.3] [--db] [--yes]" ;;
    esac
    shift
  done
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || die "Docker chưa bật."
  [ -f "$DW_HOME/lib/isolated.sh" ] || die "chưa cài. Chạy ./install.sh trong repo dev-workflow trước."
    conf=$(dw_config "$root"); CHECK="$conf/check.sh"; KNOWN="$conf/known-failing.txt"; st=$(dw_state "$root"); mkdir -p "$conf" "$st"
  DONE=false STARTED=false REPLACED=false
  TMP=$(mktemp -d); trap finish EXIT; trap 'dw_stop_child; exit 130' INT TERM HUP
  kind=$(detect); [ -n "$kind" ] || die "chỉ tự nhận được Laravel, Go và Node. Loại khác: gõ /dev-workflow:setup trong Claude Code."
  say "Repo: $kind. Cấu hình: $conf (không thêm gì vào repo)"

  if [ -f "$CHECK" ]; then
    ask "Repo đã có check. Tạo lại từ đầu? (bản cũ lưu thành .bak)" n || exit 0
    rm -f "$KNOWN.bak"; mv "$CHECK" "$CHECK.bak"
    [ -f "$KNOWN" ] && mv "$KNOWN" "$KNOWN.bak"
    REPLACED=true
  else rm -f "$KNOWN"
  fi
  STARTED=true

  case "$kind" in
    laravel)
      [ -f "$root/composer.lock" ] || die "thiếu composer.lock."
      [ -d "$root/vendor" ] || die "thiếu vendor. Chạy composer install trước."
      if [ -n "$php" ]; then src="tham số --php"; else v=$(php_version); php=${v%% *}; src=${v#* }; fi
      [ -n "$php" ] || die "không đoán được phiên bản PHP. Chạy: dw init --php 8.3"
      say "PHP: $php (theo $src). Sai thì chạy lại với --php."
      php_image "$php"
      if [ "$with_db" = true ]; then cp "$TEMPLATES/laravel.sh" "$CHECK"; else cp "$TEMPLATES/laravel-no-db.sh" "$CHECK"; fi
      set_var PHP_IMAGE "\"$IMAGE\"" ;;
    go)
      v=$(awk '$1 == "go" { split($2, a, "."); print a[1] "." a[2]; exit }' "$root/go.mod")
      say "Go: ${v:?không đọc được phiên bản trong go.mod} (theo go.mod)"
      cp "$TEMPLATES/go.sh" "$CHECK"; set_var GO_IMAGE "\"${DW_GO_IMAGE:-golang:$v}\"" ;;
    node)
      lock=$(node_lock); [ -n "$lock" ] || die "thiếu lockfile (package-lock.json, pnpm-lock.yaml hoặc yarn.lock)."
      v=$( (cat "$root/.nvmrc" 2>/dev/null; jq -r '.engines.node // ""' "$root/package.json") | grep -oE '[0-9]+' | head -n 1)
      say "Node: ${v:-22} ($([ -n "$v" ] && echo "theo .nvmrc hoặc package.json" || echo "mặc định")), $lock"
      cp "$TEMPLATES/node.sh" "$CHECK"
      set_var NODE_IMAGE "\"${DW_NODE_IMAGE:-node:${v:-22}}\""; set_var LOCKFILE "$lock" ;;
  esac

  dirty=$(git -C "$root" status --porcelain | head -n 1)
  for try in 1 2 3 4 5 6 7 8; do
    say "Chạy thử lần $try..."
    DW_PROGRESS=true
    if dw_run_check "$root"; then
      dw_mark_passed "$root" "$(dw_check_key "$root" "$(dw_tree "$root")")"
      DONE=true
      say; grep -E '^(== |Đã chạy|CẢNH BÁO)' "$st/check.log"
      say; say "PASS. Xong, Claude sẽ tự chạy check này mỗi khi sửa code trong repo."
      [ -n "$notes" ] && printf '%b' "Đã tự tắt:\n$notes"
      [ -f "$conf/known-failing.txt" ] && say "Đang bỏ qua $(grep -c . "$conf/known-failing.txt") mục hỏng từ trước: $conf/known-failing.txt"
      [ "$kind" = laravel ] && [ "$with_db" = false ] && say "KHÔNG kiểm: query, tên cột, test cần Laravel hoặc DB. Những phần đó thử trên develop."
      exit 0
    fi
    last=$(grep '^== ' "$st/check.log" | tail -n 1)
    fails=$(sed -n 's/^--- FAIL //p' "$st/check.log" | sort -u)
    if [ -n "$fails" ]; then
      say; say "Các mục này đang fail:"; printf '%s\n' "$fails" | sed 's/^/  /'
      default=y
      [ -n "$dirty" ] && { say "Repo đang có thay đổi chưa commit, có thể chính chúng làm hỏng."; default=n; }
      ask "Coi là hỏng từ trước và bỏ qua?" "$default" || break
      printf '%s\n' "$fails" >>"$conf/known-failing.txt"; continue
    fi
    case "$last" in
      "== App khởi động"*) set_var CHECK_ROUTES false; say "App không nạp được route khi thiếu cấu hình thật, tự tắt bước này."
        notes="$notes  - Nạp route: không bắt được lỗi sai tên class trong route\n"; continue ;;
      "== Lint") v=CHECK_LINT ;;
      "== Build") if [ "$kind" = node ]; then v=CHECK_BUILD; else break; fi ;;
      "== Test") if [ "$kind" = node ]; then v=CHECK_TEST; else break; fi ;;
      *) break ;;
    esac
    say; tail -n 15 "$st/check.log" | cut -c 1-300
    ask "Bước '${last#== }' đang fail. Coi là hỏng từ trước và tắt bước này?" n || break
    set_var "$v" false; notes="$notes  - ${last#== }\n"
  done
  say; tail -n 25 "$st/check.log" | cut -c 1-300
  say; say "CHƯA XONG. Bản đang dở để ở $CHECK.off, chưa được dùng nên Claude không bị ảnh hưởng."
  exit 1
}
