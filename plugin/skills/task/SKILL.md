---
name: task
description: Nhận một task code và chọn cách làm vừa đủ theo loại và mức rủi ro. Dùng khi người dùng gõ "/task", hoặc giao feature, bug, refactor, điều tra, tài liệu và muốn làm theo quy trình.
---

# Làm một task

**Trước khi sửa code, xem code ở máy có cũ không:** chạy `git fetch origin`, rồi đếm commit còn thiếu so với nhánh chính của team (`develop` nếu có, không thì `main` hoặc `master`): `git rev-list --count HEAD..origin/<nhánh>`.
- Thiếu commit: xem chúng có đụng tới phần sắp làm không (`git log --oneline HEAD..origin/<nhánh> -- <thư mục>`). Có đụng, hoặc thiếu trên 50 commit thì **dừng lại báo người dùng**, đề nghị cập nhật trước. Ít và không liên quan thì nói một câu rồi làm tiếp.
- Không tự pull, rebase, merge hay stash. Không fetch được thì nói rõ là chưa kiểm được rồi làm tiếp.
- Việc chỉ đọc (điều tra) thì chỉ cần nêu con số trong báo cáo.

Đọc `notes.md` trong thư mục `dw path` nếu có. Nói một câu: đây là loại việc gì, sẽ đi đường nào. Rồi làm luôn.

| Loại | Đường đi |
|---|---|
| Sửa nhỏ | Làm → check |
| Bug | Viết test tái hiện lỗi, thấy nó fail → sửa → check |
| Feature thường | Nêu hướng làm trong vài câu → làm kèm test → check |
| **Việc rủi ro** | Hỏi nghiệp vụ → spec, **chờ duyệt** → làm → check → review |
| Refactor | Check pass trước → sửa → check, không đổi test |
| Điều tra | Chỉ đọc. Báo cáo kèm bằng chứng (file:dòng, log), nói rõ chỗ nào là suy đoán |
| Viết tài liệu | Viết → đối chiếu từng ý với code |

**Việc rủi ro** là việc đụng tới: tiền, đăng nhập và phân quyền, migration hoặc sửa dữ liệu, hợp đồng API giữa các service. Đang làm việc nhỏ mà phát hiện có đụng thì dừng và chuyển sang đường này.

## Khi nào hỏi
Chỉ hỏi khi nghiệp vụ mơ hồ hoặc việc khó đảo ngược. Điều đọc được từ code thì tự đọc. Gom câu hỏi một lượt, mỗi câu kèm đề xuất.

## Check
- Chạy `dw check`. Chỉ một phần test: `dw check -- <tham số>`. Không chạy test bằng cách khác. Check có thể lâu nên đặt timeout của Bash là 600000.
- Fail thì tìm nguyên nhân gốc. Không sửa, bỏ qua hay xoá test cũ để cho pass; test cũ sai thì giải thích và hỏi.
- Có `known-failing.txt` trong thư mục `dw path` thì các test trong đó đang bị bỏ qua. Không tự thêm vào file này để check pass. Sửa đúng phần code mà chúng kiểm thì nói với người dùng và đề nghị sửa test đó.
- Check in `CẢNH BÁO: ... KHÔNG được chạy` thì test đó chưa kiểm gì cả. Viết lại thành test thuần nếu được; không được thì nói rõ ở phần kết thúc.
- Repo chưa có check: vẫn làm, nhưng nói rõ là **chưa kiểm gì** và nhờ người dùng chạy `dw init` ở terminal.
- Refactor hoặc bug mà check đã fail từ trước: báo người dùng trước khi sửa.

## Repo dùng chung DB (check không dựng DB)
Mở `check.sh` trong thư mục `dw path` để biết check có dựng DB không. Nếu không:
- Tách logic nghiệp vụ khỏi phần truy vấn, rồi test logic bằng `PHPUnit\Framework\TestCase` với dữ liệu giả. Chỉ tách trong phần code đang làm, không refactor lan ra.
- Đừng viết test mới cần DB rồi coi như đã kiểm: check không chạy chúng.
- Đổi query, cột hay migration thì đối chiếu tên cột với model và migration, rồi ghi ở phần kết thúc: **"Chưa kiểm, cần thử trên develop"**, kèm các bước thử cụ thể và kết quả mong đợi.

## Spec (chỉ cho việc rủi ro)
Một file `spec-<việc>.md` trong thư mục `dw path`, tối đa khoảng một trang: vì sao, quy tắc nghiệp vụ, các trường hợp kể cả lúc hỏng (gọi trùng, gọi đồng thời, bên thứ ba chết, rollback), tiêu chí nghiệm thu, cách rollback. Viết để người không đọc code cũng duyệt được. Chưa được duyệt thì chưa code.

## Review (chỉ cho việc rủi ro)
Sau khi check pass, giao cho một subagent mới, chỉ đưa đường dẫn spec và diff, không kể cách bạn đã làm. Yêu cầu: chỉ đọc, chỉ báo lỗi về tính đúng đắn và bảo mật, mỗi lỗi có file:dòng và tình huống gây lỗi, bỏ qua style. Tự đối chiếu từng lỗi với code: đúng thì sửa rồi check lại, sai thì nói vì sao.

## Kết thúc
Báo ngắn: đã đổi gì, đã kiểm gì, **chưa kiểm gì**. Không commit, push, merge hay deploy khi chưa được yêu cầu.
