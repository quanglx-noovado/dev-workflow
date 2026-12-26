#!/bin/bash
# Check nhẹ cho repo Laravel dùng chung DB với service khác: không dựng DB, nên không bao giờ cũ theo schema.
# Kiểm: cú pháp PHP, app khởi động và nạp được mọi route, test thuần (use PHPUnit\Framework\TestCase).
# Test thuần chỉ là đoán theo lớp cha: test nào vẫn tự nối DB thì sẽ fail, vì ở đây không có DB nào.
# KHÔNG kiểm: query, tên cột, dữ liệu. Những phần đó thử trên môi trường develop.
# Chạy một phần: dw check -- tests/Unit/PriceTest.php
set -euo pipefail
. "${DW_HOME:-$HOME/.dev-workflow}/lib/isolated.sh"

PHP_IMAGE="my-app-php:latest"   # image có đủ PHP extension của repo
CHECK_ROUTES=true               # false nếu app không nạp được route khi thiếu DB hay cấu hình thật
KNOWN_FAILING="$(dirname "$0")/known-failing.txt"   # test hỏng từ trước, mỗi dòng một đường dẫn, được bỏ qua

dw_begin
dw_mount vendor
dw_env APP_ENV=testing APP_KEY="base64:$(head -c 32 /dev/urandom | base64)" LOG_CHANNEL=stderr \
  CACHE_DRIVER=array CACHE_STORE=array SESSION_DRIVER=array QUEUE_CONNECTION=sync MAIL_MAILER=array
# Biến mà app đòi giá trị khác rỗng mới khởi động được thì thêm giá trị giả ở đây, ví dụ: dw_env MINIO_ENDPOINT=http://minio.invalid

if [ $# -gt 0 ]; then
  dw_run "$PHP_IMAGE" php vendor/bin/phpunit --bootstrap vendor/autoload.php "$@"
  exit
fi

dw_env "CHECK_ROUTES=$CHECK_ROUTES"
if [ -f "$KNOWN_FAILING" ]; then cp "$KNOWN_FAILING" "$DW_SNAPSHOT/.dw-known"; else : >"$DW_SNAPSHOT/.dw-known"; fi
dw_changed_files | grep 'Test\.php$' >"$DW_SNAPSHOT/.dw-changed" || true
cat >"$DW_SNAPSHOT/.dw-check.sh" <<'CHECK'
# .env của bản chụp: lấy từ .env.example, cộng các biến code đọc mà không có giá trị mặc định (để rỗng).
# Không có giá trị thật nào ở đây; biến đặt bằng dw_env vẫn được ưu tiên.
if [ -f .env.example ]; then cp .env.example .env; echo >>.env; else : >.env; fi
grep -rhoE --include='*.php' --exclude-dir=vendor --exclude-dir=node_modules --exclude-dir=tests \
  "\benv\( *['\"][A-Za-z0-9_]+['\"] *\)" . | sed -E "s/.*['\"]([A-Za-z0-9_]+)['\"].*/\1/" | sort -u \
  | while read -r key; do grep -qE "^(export +)?$key *=" .env || echo "$key=" >>.env; done

echo "== Cú pháp"
find . \( -path ./vendor -o -path ./node_modules -o -path ./storage \) -prune -o -name '*.php' ! -name '*.blade.php' -print0 \
  | xargs -0 -r -n 1 -P 8 sh -c 'out=$(php -l "$1" 2>&1) || { echo "$out"; exit 1; }' _ || exit 1

if [ "$CHECK_ROUTES" = true ]; then
  echo "== App khởi động, nạp route"
  php artisan route:list >/tmp/routes 2>&1 || { grep -v '^#[0-9]' /tmp/routes | cut -c 1-400 | tail -n 25; exit 1; }
fi

echo "== Test thuần (không khởi động Laravel)"
grep -rlE --include='*Test.php' '^use PHPUnit.Framework.TestCase;' tests | sort | grep -vxFf .dw-known >/tmp/run
bad=0; count=0
for f in $(cat /tmp/run); do
  count=$((count + 1))
  php vendor/bin/phpunit --bootstrap vendor/autoload.php "$f" >/tmp/out 2>&1 || { bad=$((bad + 1)); echo "--- FAIL $f"; tail -n 40 /tmp/out; }
done
echo "Đã chạy $count file test, $bad file fail, bỏ qua $(grep -c . .dw-known) file hỏng từ trước. Các test khác không được chạy."
grep -vxFf /tmp/run .dw-changed | while IFS= read -r f; do
  if grep -qxF "$f" .dw-known; then why="đang nằm trong known-failing.txt"; else why="cần Laravel hoặc DB"; fi
  echo "CẢNH BÁO: $f vừa đổi nhưng KHÔNG được chạy ($why)"
done
[ "$bad" -eq 0 ]
CHECK
dw_run "$PHP_IMAGE" sh .dw-check.sh
