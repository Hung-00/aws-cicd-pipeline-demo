# Hướng dẫn cài đặt (tiếng Việt)

Mất khoảng 15 phút. Bạn **không cần** tạo access key hay dán secret nào vào GitHub: GitHub Actions đăng nhập AWS bằng OIDC (token ngắn hạn).

## 0. Chuẩn bị

- Một tài khoản AWS mà bạn có quyền admin (tài khoản cá nhân, free tier là đủ).
- Region mặc định: `ap-southeast-1` (Singapore). Muốn đổi thì sửa `aws_region` trong `infra/bootstrap/variables.tf` và `infra/envs/*/variables.tf`.

## 1. Bootstrap AWS (chạy 1 lần, trong AWS CloudShell)

CloudShell là terminal ngay trong AWS Console (biểu tượng `>_` góc trên), đã đăng nhập sẵn, nên không cần cài gì trên máy bạn.

```bash
# Cài Terraform vào CloudShell
mkdir -p ~/bin && cd ~/bin
curl -sLo tf.zip https://releases.hashicorp.com/terraform/1.10.5/terraform_1.10.5_linux_amd64.zip
unzip -o tf.zip && rm tf.zip && export PATH=~/bin:$PATH

# Lấy code
cd ~ && git clone https://github.com/Hung-00/aws-cicd-pipeline-demo.git
cd aws-cicd-pipeline-demo/infra/bootstrap
```

> Nếu repo đang **private**, `git clone` sẽ hỏi đăng nhập. Cách nhanh nhất: chuyển repo sang public (nên làm vì đây là project portfolio), hoặc tải ZIP của thư mục `infra/bootstrap` rồi upload vào CloudShell (Actions → Upload file).

```bash
terraform init
terraform apply -var budget_email=EMAIL_CUA_BAN   # bỏ -var nếu không muốn cảnh báo chi phí
```

Gõ `yes` khi được hỏi. Terraform sẽ tạo:

| Tài nguyên | Mục đích | Chi phí |
|---|---|---|
| S3 bucket `tfstate-<account>-<region>` | lưu Terraform state | vài cent/tháng |
| OIDC provider GitHub | cho GitHub Actions đăng nhập không cần key | 0 |
| IAM role `cicd-demo-gha-plan` | chạy `terraform plan` trên PR (chỉ đọc) | 0 |
| IAM role `cicd-demo-gha-deploy-{dev,staging,prod}` | deploy từng môi trường | 0 |
| AWS Budget (nếu có email) | email khi chi phí dự báo vượt $4 | 0 |

**Giữ lại file `terraform.tfstate`** trong thư mục này (CloudShell giữ thư mục home lâu dài, hoặc tải về máy). Nó cần để xoá bootstrap sau này.

Sau đó in ra lệnh cấu hình GitHub:

```bash
terraform output github_setup_commands
```

## 2. Cấu hình GitHub repo

Vào repo → **Settings → Secrets and variables → Actions → tab Variables → New repository variable**, thêm 3 biến (giá trị lấy từ output ở trên):

| Tên | Ví dụ |
|---|---|
| `AWS_ACCOUNT_ID` | `123456789012` |
| `AWS_REGION` | `ap-southeast-1` |
| `TF_STATE_BUCKET` | `tfstate-123456789012-ap-southeast-1` |
| `ALARM_EMAIL` (tuỳ chọn) | email nhận cảnh báo CloudWatch |

Đây là *variables* (không phải secrets) vì không có giá trị nào bí mật.

## 3. Tạo GitHub Environments

**Settings → Environments → New environment**, tạo `dev`, `staging`, `prod`.

Với `prod`: bật **Required reviewers** và chọn chính bạn, để mỗi lần deploy prod phải bấm duyệt.

> Lưu ý: Required reviewers chỉ có trên repo **public** (hoặc gói GitHub trả phí). Repo private gói Free vẫn chạy pipeline bình thường, chỉ là prod deploy tự động không chờ duyệt.

## 4. Deploy

Vào **Actions → CD → Run workflow** (hoặc push một commit lên `main`). Pipeline chạy:

1. CI (lint, test, validate, checkov)
2. Deploy **dev** → smoke test
3. Deploy **staging** → smoke test
4. Chờ duyệt → deploy **prod** → smoke test

URL của API và link dashboard CloudWatch hiện trong phần *Summary* của mỗi job. Thử:

```bash
curl https://<api-url>/health
curl -X POST https://<api-url>/items -H 'Content-Type: application/json' -d '{"name":"hello"}'
```

Nếu bạn đặt `ALARM_EMAIL`, AWS sẽ gửi email "Subscription Confirmation", nhớ bấm xác nhận.

## 5. Quy trình làm việc hằng ngày

1. Tạo branch, sửa code, mở Pull Request.
2. CI chạy và comment kết quả `terraform plan` của cả 3 môi trường lên PR.
3. Merge → tự động lên dev → staging → (duyệt) → prod.
4. Rollback: `git revert` commit lỗi và merge, pipeline deploy lại phiên bản cũ.

## 6. Xoá toàn bộ (tránh phát sinh chi phí)

1. **Actions → Destroy environment → Run workflow**: chọn `prod`, gõ lại `prod` để xác nhận. Làm tương tự cho `staging`, `dev`.
2. Trong CloudShell, xoá bootstrap (bucket có versioning nên phải dọn trước):

```bash
cd ~/aws-cicd-pipeline-demo/infra/bootstrap
BUCKET=$(terraform output -raw tf_state_bucket)
aws s3api delete-objects --bucket "$BUCKET" --delete "$(aws s3api list-object-versions --bucket "$BUCKET" \
  --query '{Objects: [Versions, DeleteMarkers][][].{Key: Key, VersionId: VersionId}}' --output json)"
terraform destroy
```

## Xử lý lỗi thường gặp

| Lỗi | Nguyên nhân / cách sửa |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Tên repo/owner khác với `github_owner`/`github_repo` trong bootstrap, hoặc job không chạy trong đúng Environment. |
| CD báo "AWS is not configured yet" | Chưa thêm biến `AWS_ACCOUNT_ID` ở bước 2. |
| `AccessDenied` khi apply | Đổi `project` khỏi `cicd-demo` thì phải đổi ở cả bootstrap lẫn envs, vì quyền IAM giới hạn theo tiền tố tên. |
| Smoke test lỗi version mismatch | Lambda chưa kịp cập nhật; chạy lại job. |
