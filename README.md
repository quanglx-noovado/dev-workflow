# dev-workflow

Bộ quy trình dùng Claude Code cho nhiều repo. Ba việc chính:

- **Claude không báo xong khi check chưa pass.** Code đổi thì check tự chạy lúc Claude định dừng. Fail thì Claude phải sửa, tối đa 3 lần rồi báo lại bạn.
- **Test chạy qua `dw check` không chạm được DB dùng chung.** Test chạy trong container không có đường ra ngoài, với DB tạm tự tạo và tự xoá.
- **Không thêm file nào vào repo dự án.** Cấu hình nằm ở `~/.dev-workflow/` trên máy bạn.

## Cài đặt

Cần: Docker, git, jq, perl (macOS có sẵn perl).

```bash
./install.sh                       # chép lệnh dw, hỏi trước khi thêm quyền vào ~/.claude/settings.json
~/.dev-workflow/bin/dw selftest    # BẮT BUỘC pass trước khi dùng
```

Rồi trong Claude Code:

```
/plugin marketplace add <đường dẫn thư mục này>
/plugin install dev-workflow@dev-workflow
```

Khởi động lại Claude Code. Cập nhật: `git pull`, chạy lại `./install.sh`, rồi `/plugin marketplace update dev-workflow`.

## Dùng

**Mỗi repo, một lần**, ở terminal:

```bash
cd <repo> && ~/.dev-workflow/bin/dw init
```

Nó tự nhận loại repo (Laravel, Go, Node), chọn hoặc build image, chạy thử, rồi hỏi bạn có bỏ qua test hỏng sẵn không. Tuỳ chọn: `--php 8.3` khi đoán sai phiên bản, `--db` khi repo Laravel tự tạo được mọi bảng. Loại repo khác thì gõ `/dev-workflow:setup` trong Claude Code.

**Mỗi task:** gõ `/dev-workflow:task <mô tả>`. Việc nhỏ làm luôn. Việc đụng tiền, phân quyền, dữ liệu hay API giữa các service thì có spec chờ bạn duyệt.

Tự chạy ở terminal: `~/.dev-workflow/bin/dw check`, hoặc `dw check -- --filter=OrderTest` để chạy một phần.

## Hai kiểu check cho Laravel

| Mẫu | Dùng khi | Kiểm được |
|---|---|---|
| `laravel.sh` | Repo tự tạo được mọi bảng bằng migration của nó | Tất cả, kể cả query, trên DB tạm |
| `laravel-no-db.sh` | Nhiều service dùng chung DB | Cú pháp, khởi động app, route, test thuần. **Không** kiểm query và cột: thử trên develop |

DB dùng chung thì bản sao schema ở máy sẽ cũ dần, nên mẫu thứ hai cố ý không dựng DB.

## Có gì bên trong

| File | Việc |
|---|---|
| `plugin/hooks/test-guard.sh`, `find-test.pl` | Chặn Claude chạy test trực tiếp, kể cả qua `docker compose exec`; chặn `migrate:fresh`, `db:wipe`; chặn tự sửa `check.sh` |
| `plugin/hooks/check-on-stop.sh` | Chạy check khi Claude định dừng |
| `plugin/lib/isolated.sh` | Dựng mạng cách ly, DB tạm, chạy test |
| `plugin/lib/core.sh`, `plugin/bin/dw` | Nhận ra code đã đổi hay chưa, lệnh `dw` |
| `plugin/skills/` | Hai skill `setup` và `task` |
| `plugin/templates/` | Mẫu check cho Laravel, Go, Node |

## Giới hạn

- `test-guard` chống lỡ tay, không chống cố tình lách. Script tự gọi test bên trong thì nó không thấy. Lớp chắc hơn: tài khoản DB dùng chung không có quyền TRUNCATE và DROP.
- Bạn tự chạy test bằng tay hay trong IDE thì không có gì chặn.
- Repo bị sửa bằng lệnh shell từ thư mục khác (`cd ../repo-khac && sed ...`) có thể không được theo dõi. Sửa bằng công cụ Edit thì có.
- Chưa thử với PostgreSQL và Redis.

## Test

```bash
tests/run.sh       # hook và lệnh dw, không cần Docker
tests/docker.sh    # dựng lại vụ mất dữ liệu với Docker thật, cần image mysql:8.4
```
