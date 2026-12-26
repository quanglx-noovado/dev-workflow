# Hàm dùng chung cho lệnh dw và các hook. Phải chạy được với bash 3.2 (bản có sẵn trên macOS).
DW_HOME="${DW_HOME:-$HOME/.dev-workflow}"

dw_sum() { cksum | cut -d' ' -f1; }

# Thư mục gốc của repo chứa $1. Không phải repo git thì trả về lỗi.
dw_root() { git -C "$1" rev-parse --show-toplevel 2>/dev/null; }

# Tên thư mục cấu hình của repo: <owner>__<repo> theo remote origin, nên mọi worktree và mọi bản clone dùng chung.
# Repo chưa có origin thì dùng tên thư mục kèm mã băm của đường dẫn.
dw_key() {
  local url common
  url=$(git -C "$1" remote get-url origin 2>/dev/null)
  if [ -n "$url" ]; then
    printf '%s' "$url" \
      | sed -E 's#/+$##; s#\.git$##; s#^[a-z+]+://[^/]+/##; s#^[^/@]+@[^:]+:##' \
      | awk -F/ '{ if (NF > 1) print $(NF-1) "__" $NF; else print $NF }' \
      | tr -c 'A-Za-z0-9._\n-' '_'
  else
    common=$(cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P)
    printf '%s-%s\n' "$(basename "$(dirname "$common")" | tr -c 'A-Za-z0-9._\n-' '_')" "$(printf '%s' "$common" | dw_sum)"
  fi
}

dw_config() { printf '%s/repos/%s\n' "$DW_HOME" "$(dw_key "$1")"; }
dw_state() { printf '%s/state/%s-%s\n' "$DW_HOME" "$(dw_key "$1")" "$(printf '%s' "$1" | dw_sum)"; }

# Mã của toàn bộ code đang có (gồm file mới, trừ file bị gitignore). Commit mà không đổi code thì mã giữ nguyên.
# Dùng index và kho object riêng nên không đụng gì tới repo.
dw_tree() {
  local st idx objects tree
  st=$(dw_state "$1"); mkdir -p "$st/objects" || return 1
  idx="$st/index.$$"
  (
    cd "$1" || exit 1
    objects=$(cd "$(git rev-parse --git-path objects)" && pwd -P) || exit 1
    src=$(git rev-parse --git-path index)
    # -p giữ mốc thời gian: thiếu nó git sẽ bỏ sót file vừa sửa trong cùng một giây với index.
    if [ -f "$src" ]; then cp -p "$src" "$idx" || exit 1; fi
    export GIT_INDEX_FILE="$idx" GIT_OBJECT_DIRECTORY="$st/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects"
    git add -A . >/dev/null 2>&1 || exit 1
    git write-tree 2>/dev/null
  )
  tree=$?
  rm -f "$idx" "$idx.lock"
  return $tree
}

# Có file nào ngoài tài liệu đổi giữa hai mã code không? Không so được thì coi như có.
dw_code_changed() {
  local objects names
  [ "$2" = "$3" ] && return 1
  [ "$2" = unknown ] && return 0
  objects=$(cd "$1" && cd "$(git rev-parse --git-path objects)" && pwd -P)
  names=$(GIT_OBJECT_DIRECTORY="$(dw_state "$1")/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects" \
    git -C "$1" diff-tree -r --name-only "$2" "$3" 2>/dev/null) || return 0
  printf '%s\n' "$names" | grep -Eqv '(\.(md|txt|rst|adoc)"?$|^$)'
}

# Mã của cặp (code, check.sh): đổi một trong hai thì phải check lại.
dw_check_key() { printf '%s-%s\n' "$2" "$(dw_sum <"$(dw_config "$1")/check.sh")"; }

# Code hiện tại đã pass chưa? Từ lần pass tới giờ chỉ đổi tài liệu thì vẫn tính là pass.
dw_passed() { # root tree
  local key passed
  passed=$(cat "$(dw_state "$1")/passed" 2>/dev/null) || return 1
  key=$(dw_check_key "$1" "$2")
  [ "${passed#*-}" = "${key#*-}" ] && ! dw_code_changed "$1" "${passed%%-*}" "$2"
}

# Ghi nhận pass, giữ lại các dòng "CẢNH BÁO:" mà check in ra để báo người dùng lúc Claude dừng.
dw_mark_passed() { # root key
  local st; st=$(dw_state "$1")
  printf '%s' "$2" >"$st/passed"
  grep '^CẢNH BÁO:' "$st/check.log" >"$st/warnings"
  rm -f "$st/warnings-shown"
}

# In cảnh báo của lần pass gần nhất, mỗi lần pass chỉ in một lần.
dw_take_warnings() {
  local st; st=$(dw_state "$1")
  [ -s "$st/warnings" ] && [ ! -f "$st/warnings-shown" ] || return 0
  : >"$st/warnings-shown"
  cat "$st/warnings"
}

# Ghi lại code lúc phiên bắt đầu đụng vào repo, để sau này biết phiên này có đổi gì không.
dw_track() { # session dir
  local root file tree
  root=$(dw_root "$2") || return 0
  file="$DW_HOME/state/sessions/$1/$(printf '%s' "$root" | dw_sum)"
  [ -f "$file" ] && return 0
  mkdir -p "$(dirname "$file")" || return 1
  tree=$(dw_tree "$root") || tree=unknown
  printf '%s\n%s\n' "$root" "${tree:-unknown}" >"$file"
}

# Dừng check đang chạy và chờ nó dọn container (dùng khi người dùng bấm Ctrl+C).
DW_CHILD=""
dw_stop_child() { [ -n "$DW_CHILD" ] || return 0; kill -TERM -- "-$DW_CHILD" 2>/dev/null; wait "$DW_CHILD" 2>/dev/null; DW_CHILD=""; }

# Chạy check.sh của repo, có giới hạn giờ. Trả về 0 pass, 124 quá giờ, còn lại là fail. Log ở <state>/check.log.
dw_run_check() { # root args...
  local root=$1 st pid waited=0 limit="${DW_TIMEOUT:-1200}" rc shown=0 steps
  shift
  st=$(dw_state "$root"); mkdir -p "$st"
  set -m
  (cd "$root" && DW_REPO_ROOT="$root" exec bash "$(dw_config "$root")/check.sh" "$@") >"$st/check.log" 2>&1 </dev/null &
  pid=$!; DW_CHILD=$pid
  set +m
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$limit" ]; then
      kill -TERM -- "-$pid" 2>/dev/null
      wait "$pid" 2>/dev/null; DW_CHILD=""
      echo "dev-workflow: check chạy quá $limit giây nên bị dừng." >>"$st/check.log"
      return 124
    fi
    sleep 1; waited=$((waited + 1))
    if [ "${DW_PROGRESS:-false}" = true ]; then
      steps=$(grep -cE '^== |: Pulling from ' "$st/check.log")
      if [ "$steps" -gt "$shown" ]; then
        grep -E '^== |: Pulling from ' "$st/check.log" | tail -n +$((shown + 1)) | sed -E 's/^== /  /; s/^.*: Pulling from (.*)/  Tải image \1/'
        shown=$steps
      fi
      [ $((waited % 30)) -eq 0 ] && echo "  ... vẫn đang chạy (${waited}s)"
    fi
  done
  wait "$pid"; rc=$?; DW_CHILD=""
  [ "$rc" -eq 124 ] && rc=1
  return "$rc"
}
