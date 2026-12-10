# Kiến trúc hệ thống

> Bản tiếng Anh (cho nhà tuyển dụng): [ARCHITECTURE.md](ARCHITECTURE.md). Các sơ đồ Mermaid chi tiết nằm ở bản tiếng Anh.

![Sơ đồ kiến trúc](images/architecture.svg)

Hệ thống chia làm 3 lớp:

1. **Lớp phân phối (GitHub):** mã nguồn, pull request, và các workflow GitHub Actions để kiểm thử và triển khai.
2. **Lớp tin cậy (IAM + S3):** cách GitHub chứng minh danh tính với AWS mà không cần lưu key, và nơi Terraform lưu state.
3. **Lớp runtime (AWS, mỗi môi trường một bản):** API mà người dùng gọi, cùng hệ thống giám sát.

## 1. Runtime: mỗi môi trường chạy gì

`Client → API Gateway (HTTP API) → Lambda (Python) → DynamoDB`, tất cả gửi log/metric về CloudWatch; alarm gửi thông báo qua SNS tới email.

| Thành phần | Lý do chọn |
|---|---|
| **API Gateway HTTP API** | Rẻ hơn REST API khoảng 70%, độ trễ thấp hơn, có throttling và access log dạng JSON. |
| **Lambda Python 3.12, arm64** | Không phải quản lý server, không tốn tiền khi không có request, tính tiền theo ms. arm64 (Graviton) rẻ hơn x86 khoảng 20%. |
| **DynamoDB on-demand** | Truy cập theo `id` rất hợp key-value. Không tốn tiền khi idle, không cần tính capacity. Mã hoá dữ liệu, prod bật backup PITR. |
| **CloudWatch + SNS** | Có sẵn trong AWS, không cần agent. Free tier đủ cho 3 dashboard và 9 alarm. |

Vòng đời một request: API Gateway khớp route (ví dụ `POST /items`), áp throttling, gọi Lambda. Handler kiểm tra input, ghi vào DynamoDB, ghi một dòng log JSON (`route`, `status`, `duration_ms`, `request_id`) rồi trả về JSON. Lỗi không lường trước trả về 500, được log là `unhandled_error` và kích hoạt alarm.

## 2. Tin cậy: GitHub deploy mà không cần AWS key

1. Job GitHub (chạy trong environment, ví dụ `staging`) xin GitHub một **OIDC token** (JWT có chữ ký, sống vài phút).
2. Token có trường `sub = repo:Hung-00/aws-cicd-pipeline-demo:environment:staging`.
3. Job gửi token cho AWS STS (`AssumeRoleWithWebIdentity`).
4. STS kiểm tra chữ ký, `aud`, và `sub` có khớp trust policy của role `cicd-demo-gha-deploy-staging` không.
5. Nếu khớp, STS cấp **credentials tạm thời** (hết hạn trong 1 giờ) để chạy `terraform apply`.

Điểm quan trọng:

- **Không có secret nào trong GitHub.** Repo chỉ lưu *variables* không bí mật (account ID, region, tên bucket).
- **Mỗi môi trường một role.** Role prod chỉ tin token có `environment:prod`, nên job dev hay branch lạ không thể lấy quyền prod.
- **Quyền giới hạn.** Role chỉ được ghi vào tài nguyên tên `cicd-demo-<env>-*` và file state của chính môi trường đó.
- **Bootstrap tách riêng.** OIDC provider, role, bucket state do người có quyền admin tạo một lần (`infra/bootstrap`). Pipeline không tự sửa quyền của chính nó.

## 3. Phân phối: luồng CI/CD

**Khi mở Pull Request (CI):** ruff + pytest (coverage ≥ 90%) → terraform fmt/validate/tflint → Checkov → `terraform plan` cho cả 3 môi trường bằng role chỉ đọc, kết quả được comment lên PR.

**Khi merge vào main (CD):** dev (plan → apply → smoke test) → staging (như trên) → chờ duyệt → prod (như trên).

Các nguyên tắc pipeline đảm bảo:

- **Cùng một artifact đi qua mọi môi trường.** Cùng commit, cùng module Terraform; chỉ khác `terraform.tfvars`.
- **Lỗi là dừng.** Mỗi bước phụ thuộc bước trước; smoke test dev lỗi thì không lên staging.
- **Smoke test kiểm tra đúng phiên bản.** `/health` phải trả về đúng commit SHA vừa deploy, sau đó thử tạo/đọc/xoá dữ liệu.
- **Không apply chồng nhau.** `concurrency` xếp hàng các lần deploy cho mỗi môi trường và không bao giờ huỷ một `terraform apply` đang chạy.
- **Rollback = revert.** `git revert` commit lỗi rồi merge, pipeline deploy lại bản cũ qua đúng các cổng kiểm tra.

## 4. Môi trường và state

Một module `infra/modules/service` dùng chung; mỗi thư mục `infra/envs/<env>` chỉ khai báo backend và cấu hình riêng (`terraform.tfvars`). Mỗi môi trường có file state riêng trong cùng một bucket S3 (có versioning, mã hoá, khoá bằng lockfile). Hỏng state dev không ảnh hưởng prod; `destroy` một môi trường không đụng môi trường khác.

| | dev | staging | prod |
|---|---|---|---|
| Lambda memory | 128 MB | 256 MB | 256 MB |
| Giữ log | 3 ngày | 7 ngày | 30 ngày |
| Backup DynamoDB (PITR) | tắt | tắt | bật |
| Ngưỡng alarm p95 | 2000 ms | 1000 ms | 800 ms |

## 5. Giám sát và cảnh báo

| Tín hiệu | Nguồn | Điều kiện alarm |
|---|---|---|
| Lỗi Lambda | `AWS/Lambda Errors` | > 0 trong 5 phút |
| Lỗi server | `AWS/ApiGateway 5xx` | > 2 trong 5 phút |
| Độ trễ | `Latency p95` | vượt ngưỡng 2 trong 3 chu kỳ |
| Lỗi trong log | Logs Insights trên dashboard | (xem trực quan) |
| Drift hạ tầng | `drift.yml` hằng tuần | workflow báo lỗi |
| Chi phí | AWS Budget | email khi dự báo vượt 80% của $5 |

## 6. Bảo mật

- Không có AWS access key ở bất kỳ đâu, chỉ dùng OIDC.
- `.gitignore` loại trừ Terraform state, plan, `*.auto.tfvars` (có thể chứa giá trị nhạy cảm).
- Role của Lambda chỉ có 4 quyền DynamoDB trên đúng 1 bảng.
- Mã hoá dữ liệu: DynamoDB và S3 state; bucket chặn hoàn toàn truy cập public.
- Throttling API giới hạn lạm dụng và chi phí.
- Checkov quét Terraform trên mọi PR; workflow mặc định chỉ có quyền `contents: read`.

## 7. Đánh đổi đã biết

- Role pipeline dùng policy `ReadOnlyAccess` để Terraform đọc được trạng thái; rộng hơn mức cần thiết, môi trường production thật nên viết policy đọc riêng.
- Quyền API Gateway chỉ giới hạn theo region vì ARN của HTTP API chứa ID chứ không chứa tên.
- State của bootstrap để local (vì nó tạo ra chính bucket chứa state).
- Duyệt thủ công cho prod cần repo public (hoặc gói GitHub trả phí).
