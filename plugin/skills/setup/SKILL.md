---
name: setup
description: Tạo check cách ly cho repo hiện tại để Claude tự kiểm code mà không chạm DB dùng chung. Dùng khi người dùng gõ "/setup", "setup repo này", hoặc khi repo chưa có check.
---

# Setup một repo

**Repo Laravel, Go hay Node: dừng ở đây**, bảo người dùng chạy `dw init` ở terminal (hoặc `~/.dev-workflow/bin/dw init`). Lệnh đó tự chọn image, chạy thử và chỉnh check. Bạn không chạy hộ được.
Chỉ làm các bước dưới khi repo thuộc loại khác, `dw init` không xong, hoặc người dùng cần check đặc biệt (nhiều DB, bước kiểm riêng).

Kết quả là hai file nằm **ngoài** repo, trong thư mục mà `dw path` in ra. Không thêm hay sửa file nào trong repo.

1. **Kiểm máy.** Nếu `~/.dev-workflow/lib/isolated.sh` chưa có, bảo người dùng chạy `./install.sh` trong repo dev-workflow rồi dừng.
2. **Đọc repo.** Tìm: ngôn ngữ và phiên bản, lệnh test, image dev trong `docker-compose*.yml` hoặc `Dockerfile`, loại DB, Redis, tên biến môi trường DB (đọc `.env.example` và file config, **không** đọc `.env`).
3. **Tìm chỗ nguy hiểm.** Grep `RefreshDatabase`, `DatabaseMigrations`, `DatabaseTruncation`, `TRUNCATE`, `migrate:fresh`, `db:wipe`, và host DB ghi cứng trong test hay `phpunit.xml`. Ghi lại để báo người dùng.
4. **Chọn có dựng DB tạm hay không.** Chỉ dựng khi repo **tự tạo được mọi bảng nó dùng** bằng migration của chính nó.
   Bảng do service khác tạo, nhiều service dùng chung DB, hoặc migration không chạy được từ DB trống: **không dựng DB**, chọn mẫu check nhẹ. Đừng nạp file dump schema cũ trong repo và đừng dump từ DB dùng chung: bản sao sẽ lệch dần, check fail vì schema chứ không phải vì code.
5. **Viết `check.sh.proposed`** vào thư mục của `dw path`, dựa trên mẫu gần nhất:
   - Laravel tự quản lý DB: `${CLAUDE_PLUGIN_ROOT}/templates/laravel.sh`
   - Laravel dùng chung DB: `${CLAUDE_PLUGIN_ROOT}/templates/laravel-no-db.sh`
   - Go: `${CLAUDE_PLUGIN_ROOT}/templates/go.sh`
   - Node, frontend: `${CLAUDE_PLUGIN_ROOT}/templates/node.sh`
   - Loại khác: viết theo cùng khung `dw_begin` → `dw_db` nếu cần → `dw_run`.

   Image: ưu tiên image dev đang có trên máy người dùng. Không xem được Docker thì hỏi họ kết quả `docker images`, đừng lấy đại image deploy trong `Dockerfile` vì có thể cần quyền registry.
   Mọi test phải chạy qua `dw_run`. Không gọi test trực tiếp trên máy, không dùng `docker compose exec`, không mount `.env`.
   Repo dùng tên biến DB khác thì thêm bằng `dw_env`, giá trị trỏ tới host `db`, database `app_test`, user và mật khẩu `dw`.
6. **Viết `notes.md`** cùng chỗ, tối đa 30 dòng: chỉ những điều không đọc ra được từ code. Check nhẹ thì ghi rõ một dòng: check không kiểm query và cột. Chưa có gì thì bỏ qua file này.
7. **Bàn giao.** Nói ngắn gọn: check chạy gì, **không** kiểm gì, dùng image nào, chỗ nguy hiểm đã thấy ở bước 3. Rồi đưa lệnh để người dùng tự chạy sau khi đọc file:
   ```bash
   cd "<đường dẫn dw path>" && mv check.sh.proposed check.sh
   ```
   Hook và quyền chặn bạn tự sửa `check.sh`; đừng lách.
8. Khi người dùng đã áp dụng, chạy `dw check`. Fail vì thiếu cấu hình thì đề xuất bản `check.sh.proposed` mới. Fail vì test vốn đã hỏng (không phải do thay đổi chưa commit) thì báo danh sách, không tự sửa. Người dùng đồng ý bỏ qua thì đề nghị họ ghi các file đó vào `known-failing.txt` cạnh `check.sh` (mẫu `laravel-no-db.sh` đọc file này).
