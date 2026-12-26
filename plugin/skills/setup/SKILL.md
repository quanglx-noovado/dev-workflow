---
name: setup
description: Tạo check cách ly cho repo hiện tại để Claude tự kiểm code mà không chạm DB dùng chung. Dùng khi người dùng gõ "/setup", "setup repo này", hoặc khi repo chưa có check.
---

# Setup một repo

Kết quả là hai file nằm **ngoài** repo, trong thư mục mà `dw path` in ra. Không thêm hay sửa file nào trong repo.

1. **Kiểm máy.** Nếu `~/.dev-workflow/lib/isolated.sh` chưa có, bảo người dùng chạy `./install.sh` trong repo dev-workflow rồi dừng.
2. **Đọc repo.** Tìm: ngôn ngữ và phiên bản, lệnh test, image dev trong `docker-compose*.yml` hoặc `Dockerfile`, loại DB, Redis, tên biến môi trường DB (đọc `.env.example` và file config, **không** đọc `.env`).
3. **Tìm chỗ nguy hiểm.** Grep `RefreshDatabase`, `DatabaseMigrations`, `DatabaseTruncation`, `TRUNCATE`, `migrate:fresh`, `db:wipe`, và host DB ghi cứng trong test hay `phpunit.xml`. Ghi lại để báo người dùng.
4. **Viết `check.sh.proposed`** vào thư mục của `dw path`, dựa trên mẫu gần nhất:
   - Laravel: `${CLAUDE_PLUGIN_ROOT}/templates/laravel.sh`
   - Go: `${CLAUDE_PLUGIN_ROOT}/templates/go.sh`
   - Node, frontend: `${CLAUDE_PLUGIN_ROOT}/templates/node.sh`
   - Loại khác: viết theo cùng khung `dw_begin` → `dw_db` nếu cần → `dw_run`.

   Mọi test phải chạy qua `dw_run`. Không gọi test trực tiếp trên máy, không dùng `docker compose exec`, không mount `.env`.
   Repo dùng tên biến DB khác thì thêm bằng `dw_env`, giá trị trỏ tới host `db`, database `app_test`, user và mật khẩu `dw`.
5. **Viết `notes.md`** cùng chỗ, tối đa 30 dòng: chỉ những điều không đọc ra được từ code. Chưa có gì thì bỏ qua file này.
6. **Bàn giao.** Nói ngắn gọn: check chạy gì, dùng image nào, chỗ nguy hiểm đã thấy ở bước 3. Rồi đưa lệnh để người dùng tự chạy sau khi đọc file:
   ```bash
   cd "<đường dẫn dw path>" && mv check.sh.proposed check.sh
   ```
   Hook và quyền chặn bạn tự sửa `check.sh`; đừng lách.
7. Khi người dùng đã áp dụng, chạy `dw check`. Fail vì thiếu cấu hình thì đề xuất bản `check.sh.proposed` mới. Fail vì test vốn đã hỏng thì báo danh sách test hỏng, không tự sửa.
