# dev-workflow

Bộ quy trình dùng Claude Code cho nhiều repo. Ba việc chính:

- **Claude không báo xong khi check chưa pass.** Code đổi thì check tự chạy lúc Claude định dừng. Fail thì Claude phải sửa, tối đa 3 lần rồi báo lại bạn.
- **Test chạy qua `dw check` không chạm được DB dùng chung.** Test chạy trong container không có đường ra ngoài và không thấy `.env`.
- **Không thêm file nào vào repo dự án.** Cấu hình nằm ở `~/.dev-workflow/` trên máy bạn.

## Cài đặt (một lần cho mỗi máy)

Cần: Docker, git, jq, perl (macOS có sẵn perl).

```bash
./install.sh                       # chép lệnh dw, hỏi trước khi thêm quyền vào ~/.claude/settings.json
~/.dev-workflow/bin/dw selftest    # BẮT BUỘC pass trước khi dùng
echo 'export PATH="$HOME/.dev-workflow/bin:$PATH"' >> ~/.zshrc   # để gõ gọn là dw
```

Rồi trong Claude Code:

```
/plugin marketplace add <đường dẫn thư mục này>
/plugin install dev-workflow@dev-workflow
```

Khởi động lại Claude Code.

**Cập nhật:** `git pull && ./install.sh --yes`, rồi khởi động lại Claude Code. Cấu hình các repo được giữ nguyên.

## Thêm một repo

```bash
cd <repo>
git fetch && git status -sb | head -1    # code cũ thì pull trước, không thì danh sách test hỏng sẵn sẽ sai
dw init
```

`dw init` nhận loại repo, chọn image có sẵn hoặc build cái mới, chạy thử, rồi hỏi bạn có bỏ qua test hỏng sẵn không. Bỏ dở hay Ctrl+C thì check cũ được giữ nguyên.

| Loại | Kiểm gì | Bỏ qua test hỏng theo |
|---|---|---|
| Laravel (mặc định) | Cú pháp, nạp route, test thuần (`use PHPUnit\Framework\TestCase`) | File |
| Laravel, `dw init --db` | Migration và toàn bộ test trên DB tạm | Không hỗ trợ |
| Go | `go build`, `go test` mọi package. Test cần DB sẽ fail | Package |
| Node | `lint`, `build`, `test` có trong `package.json` | Tắt cả bước |

- Đoán sai phiên bản PHP: `dw init --php 8.3`.
- Loại repo khác hoặc cần check đặc biệt: gõ `/dev-workflow:setup` trong Claude Code.

**Vì sao Laravel mặc định không dựng DB?** Khi nhiều service dùng chung một DB, bản sao schema ở máy sẽ cũ dần, và check fail vì schema chứ không phải vì code. Query, tên cột và test cần Laravel thì thử trên develop. Chỉ dùng `--db` khi repo tự tạo được mọi bảng bằng migration của chính nó.

## Dùng hằng ngày

| Muốn | Làm |
|---|---|
| Giao việc | `/dev-workflow:task <mô tả>` trong Claude Code |
| Tự chạy check | `dw check` |
| Chạy một phần | `dw check -- tests/Unit/PriceTest.php` (Go: `dw check -- -run TestPrice ./internal/price`) |
| Xem cấu hình của repo | `dw path` |
| Xoá trạng thái tạm | `dw clean` |

Việc nhỏ thì Claude làm luôn. Việc đụng tiền, đăng nhập và phân quyền, dữ liệu hay API giữa các service thì có spec chờ bạn duyệt.

**PASS nghĩa là gì?** Chỉ là những gì check có chạy đều ổn. Test vừa thêm hoặc sửa mà không được chạy thì mẫu Laravel mặc định in `CẢNH BÁO: ... KHÔNG được chạy`, và bạn thấy lại dòng đó khi Claude dừng.

## File của bạn, Claude không được sửa

Nằm trong thư mục mà `dw path` in ra:

- `check.sh`: check gồm những bước nào.
- `known-failing.txt`: test hỏng từ trước, đang được bỏ qua. Sửa xong test nào thì xoá dòng đó.

## Có gì bên trong

| File | Việc |
|---|---|
| `plugin/bin/dw`, `plugin/lib/init.sh` | Lệnh `dw`, phần tự cài một repo |
| `plugin/lib/core.sh` | Nhận ra code đã đổi hay chưa, chạy check có giới hạn giờ |
| `plugin/lib/isolated.sh` | Mạng cách ly, bản chụp code, DB tạm, chạy lệnh trong container |
| `plugin/lib/selftest.sh` | Bài thử cách ly trên máy bạn |
| `plugin/hooks/test-guard.sh`, `find-test.pl` | Chặn Claude chạy test trực tiếp (kể cả qua `docker compose exec`), `migrate:fresh`, `db:wipe`, `dw init`, và tự sửa hai file ở trên |
| `plugin/hooks/check-on-stop.sh` | Chạy check khi Claude định dừng |
| `plugin/skills/` | `task`: làm việc theo loại và rủi ro. `setup`: cài repo loại đặc biệt |
| `plugin/templates/` | Mẫu check |

## Giới hạn

- `test-guard` chống lỡ tay, không chống cố tình lách. Script tự gọi test bên trong thì nó không thấy. Lớp chắc hơn: tài khoản DB dùng chung không có quyền TRUNCATE và DROP.
- Bạn tự chạy test bằng tay hay trong IDE thì không có gì chặn.
- Repo bị sửa bằng lệnh shell từ thư mục khác (`cd ../repo-khac && sed ...`) có thể không được theo dõi. Sửa bằng công cụ Edit thì có.
- Go có module nội bộ: máy phải có Go và tải được module đó. Node monorepo nhiều `package.json` chưa hỗ trợ.
- Chưa thử thật: PostgreSQL, Redis, pnpm, yarn.

## Test

```bash
tests/run.sh       # hook và lệnh dw, không cần Docker
tests/docker.sh    # dựng lại vụ mất dữ liệu với Docker thật, cần image mysql:8.4
```
