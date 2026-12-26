# dw init: create the check for this repo, run it and adjust it until it passes. The user runs this in a terminal.
# Sourced by bin/dw after core.sh. Must run on bash 3.2.

say() { printf '%s\n' "$*"; }
die() { printf 'dw init: %s\n' "$*" >&2; exit 1; }
ask() { # question default(y|n)
  local answer hint="[y/N]"
  [ "$ASSUME_YES" = true ] && return 0
  [ "$2" = y ] && hint="[Y/n]"
  printf '%s %s ' "$1" "$hint"
  read -r answer || answer=n
  case "${answer:-$2}" in y | Y | yes) return 0 ;; *) return 1 ;; esac
}
set_var() { # name value: rewrite the NAME=... line in check.sh
  awk -v k="$1" -v v="$2" 'index($0, k "=") == 1 { print k "=" v; next } { print }' "$CHECK" >"$CHECK.tmp" && mv "$CHECK.tmp" "$CHECK"
}

detect() {
  if [ -f "$root/artisan" ] && [ -f "$root/composer.json" ]; then echo laravel
  elif [ -f "$root/go.mod" ]; then echo go
  elif [ -f "$root/package.json" ]; then echo node
  fi
}

# --- PHP: version and image
php_version() { # prints "8.3 source"
  local v
  v=$(jq -r '.config.platform.php // ""' "$root/composer.json" | grep -oE '^[0-9]+\.[0-9]+')
  [ -n "$v" ] && { echo "$v composer.json"; return; }
  v=$(grep -hiE '^FROM ' "$root"/Dockerfile* 2>/dev/null | grep -oiE 'php[:_-]?[78]\.?[0-9]' | head -n 1 | tr -cd '0-9')
  [ -n "$v" ] && { echo "${v%?}.${v#?} Dockerfile"; return; }
  v=$(jq -r '.require.php // ""' "$root/composer.json" | grep -oE '[78]\.[0-9]+' | sort -t. -k1,1n -k2,2n | tail -n 1)
  [ -n "$v" ] && echo "$v composer.json"
}
php_extensions() { # extensions required by the packages in composer.lock
  jq -r '(.platform, ((.packages // []) + (."packages-dev" // []) | .[] | .require)) // {} | keys[] | strings | select(startswith("ext-"))' "$root/composer.lock" \
    | sed 's/^ext-//' | tr 'A-Z' 'a-z' | sort -u
}
# shellcheck disable=SC2086
php_in() { docker run --rm --network none --entrypoint php ${DW_DOCKER_ARGS:-} "$@" 2>/dev/null; }
php_missing() { # image: prints the missing extensions
  php_in "$1" -m | tr 'A-Z' 'a-z' | sort -u >"$TMP/have"
  { php_extensions; echo pdo_mysql; } | sort -u | grep -vxFf "$TMP/have" | grep -vx 'zend-opcache'
}
php_image() { # version: sets IMAGE
  local want=$1 i got exts builtin
  for i in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -v '<none>' | grep -iE '(^|[^a-z])(php|laradock|laravel|sail)' | awk '{ first = /^dw-php/ ? 0 : 1; print first, $0 }' | sort -s -k1,1n | cut -d' ' -f2); do
    got=$(php_in "$i" -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')
    [ "$got" = "$want" ] || continue
    [ -z "$(php_missing "$i")" ] && { IMAGE=$i; say "Image: $i (already on this machine)"; return; }
  done
  say "No PHP $want image has all the extensions, building one for tests (a few minutes, only once)..."
  docker pull -q "php:$want-cli" >/dev/null || die "could not pull php:$want-cli."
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
  say "Extensions: $exts"
  docker build -t "$IMAGE" "$TMP/image" || die "the image build failed, see above."
  say "Image: $IMAGE (just built)"
}

node_lock() { local f; for f in package-lock.json pnpm-lock.yaml yarn.lock; do [ -f "$root/$f" ] && { echo "$f"; return; }; done; }

# Leaving early (failure, "no", Ctrl+C) never leaves a half-made check behind; an existing check is restored.
finish() {
  [ "$DONE" = true ] || {
    [ "$STARTED" = true ] && [ -f "$CHECK" ] && mv "$CHECK" "$CHECK.off"
    if [ "$REPLACED" = true ]; then
      mv "$CHECK.bak" "$CHECK"; rm -f "$KNOWN"
      [ -f "$KNOWN.bak" ] && mv "$KNOWN.bak" "$KNOWN"
      say "The repo's previous check was kept."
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
      *) die "unknown option '$1'. Usage: dw init [--php 8.3] [--db] [--yes]" ;;
    esac
    shift
  done
  command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || die "Docker is not running."
  [ -f "$DW_HOME/lib/isolated.sh" ] || die "not installed. Run ./install.sh in the dev-workflow repo first."
    conf=$(dw_config "$root"); CHECK="$conf/check.sh"; KNOWN="$conf/known-failing.txt"; st=$(dw_state "$root"); mkdir -p "$conf" "$st"
  DONE=false STARTED=false REPLACED=false
  TMP=$(mktemp -d); trap finish EXIT; trap 'dw_stop_child; exit 130' INT TERM HUP
  kind=$(detect); [ -n "$kind" ] || die "only Laravel, Go and Node are detected. For anything else, type /dev-workflow:setup in Claude Code."
  say "Repo: $kind. Config: $conf (nothing is added to the repo)"

  if [ -f "$CHECK" ]; then
    ask "This repo already has a check. Recreate it? (the old one is saved as .bak)" n || exit 0
    rm -f "$KNOWN.bak"; mv "$CHECK" "$CHECK.bak"
    [ -f "$KNOWN" ] && mv "$KNOWN" "$KNOWN.bak"
    REPLACED=true
  else rm -f "$KNOWN"
  fi
  STARTED=true

  case "$kind" in
    laravel)
      [ -f "$root/composer.lock" ] || die "composer.lock is missing."
      [ -d "$root/vendor" ] || die "vendor is missing. Run composer install first."
      if [ -n "$php" ]; then src="--php"; else v=$(php_version); php=${v%% *}; src=${v#* }; fi
      [ -n "$php" ] || die "could not detect the PHP version. Run: dw init --php 8.3"
      say "PHP: $php (from $src). If that is wrong, run again with --php."
      php_image "$php"
      if [ "$with_db" = true ]; then cp "$TEMPLATES/laravel.sh" "$CHECK"; else cp "$TEMPLATES/laravel-no-db.sh" "$CHECK"; fi
      set_var PHP_IMAGE "\"$IMAGE\"" ;;
    go)
      v=$(awk '$1 == "go" { split($2, a, "."); print a[1] "." a[2]; exit }' "$root/go.mod")
      say "Go: ${v:?no version found in go.mod} (from go.mod)"
      cp "$TEMPLATES/go.sh" "$CHECK"; set_var GO_IMAGE "\"${DW_GO_IMAGE:-golang:$v}\"" ;;
    node)
      lock=$(node_lock); [ -n "$lock" ] || die "no lockfile found (package-lock.json, pnpm-lock.yaml or yarn.lock)."
      v=$( (cat "$root/.nvmrc" 2>/dev/null; jq -r '.engines.node // ""' "$root/package.json") | grep -oE '[0-9]+' | head -n 1)
      say "Node: ${v:-22} ($([ -n "$v" ] && echo "from .nvmrc or package.json" || echo "default")), $lock"
      cp "$TEMPLATES/node.sh" "$CHECK"
      set_var NODE_IMAGE "\"${DW_NODE_IMAGE:-node:${v:-22}}\""; set_var LOCKFILE "$lock" ;;
  esac

  dirty=$(git -C "$root" status --porcelain | head -n 1)
  for try in 1 2 3 4 5 6 7 8; do
    say "Trial run $try..."
    DW_PROGRESS=true
    if dw_run_check "$root"; then
      dw_mark_passed "$root" "$(dw_check_key "$root" "$(dw_tree "$root")")"
      DONE=true
      say; grep -E '^(== |Ran |WARNING)' "$st/check.log"
      say; say "PASS. Done. Claude now runs this check whenever it changes code in this repo."
      [ -n "$notes" ] && printf '%b' "Turned off:\n$notes"
      [ -f "$conf/known-failing.txt" ] && say "Skipping $(grep -c . "$conf/known-failing.txt") known failing item(s): $conf/known-failing.txt"
      [ "$kind" = laravel ] && [ "$with_db" = false ] && say "NOT checked: queries, column names, tests that need Laravel or a database. Try those on your dev environment."
      exit 0
    fi
    last=$(grep '^== ' "$st/check.log" | tail -n 1)
    fails=$(sed -n 's/^--- FAIL //p' "$st/check.log" | sort -u)
    if [ -n "$fails" ]; then
      say; say "These are failing:"; printf '%s\n' "$fails" | sed 's/^/  /'
      default=y
      [ -n "$dirty" ] && { say "The repo has uncommitted changes, which may be the cause."; default=n; }
      ask "Treat them as already broken and skip them?" "$default" || break
      printf '%s\n' "$fails" >>"$conf/known-failing.txt"; continue
    fi
    case "$last" in
      "== App boots"*) set_var CHECK_ROUTES false; say "The app cannot load its routes without real config, turning this step off."
        notes="$notes  - Route loading: wrong class names in routes will not be caught\n"; continue ;;
      "== Lint") v=CHECK_LINT ;;
      "== Build") if [ "$kind" = node ]; then v=CHECK_BUILD; else break; fi ;;
      "== Test") if [ "$kind" = node ]; then v=CHECK_TEST; else break; fi ;;
      *) break ;;
    esac
    say; tail -n 15 "$st/check.log" | cut -c 1-300
    ask "Step '${last#== }' is failing. Treat it as already broken and turn it off?" n || break
    set_var "$v" false; notes="$notes  - ${last#== }\n"
  done
  say; tail -n 25 "$st/check.log" | cut -c 1-300
  say; say "NOT DONE. The draft is at $CHECK.off. It is not in use, so Claude is not affected."
  exit 1
}
