# Architecture

> Vietnamese version: [ARCHITECTURE.vi.md](ARCHITECTURE.vi.md)

![Architecture diagram](images/architecture.svg)

The system has three layers:

1. **Delivery layer (GitHub):** source code, pull requests, and the GitHub Actions workflows that test and deploy it.
2. **Trust layer (AWS IAM + S3):** how GitHub proves who it is to AWS without stored keys, and where Terraform keeps its state.
3. **Runtime layer (AWS, one copy per environment):** the API that users call, and the monitoring around it.

## 1. Runtime: what runs in each environment

```mermaid
flowchart LR
    C([Client]) -->|HTTPS| APIGW[API Gateway<br/>HTTP API]
    APIGW -->|AWS_PROXY, payload v2| L[Lambda<br/>handler.py]
    L -->|Scan / Get / Put / Delete| D[(DynamoDB<br/>cicd-demo-ENV-items)]
    APIGW -. access logs + metrics .-> CW[CloudWatch]
    L -. JSON logs + metrics .-> CW
    L -. traces .-> X[X-Ray]
    D -. metrics .-> CW
    CW -->|alarm state change| SNS[SNS topic] --> E([E-mail])
```

| Component | Why this choice |
|---|---|
| **API Gateway HTTP API** | Cheaper (about 70% less than REST API) and lower latency. Gives per-route throttling and JSON access logs, which is all this API needs. |
| **Lambda, Python 3.12, arm64** | No servers to patch, scales to zero, billed per ms. Graviton (arm64) is about 20% cheaper than x86. |
| **DynamoDB on-demand** | Key-value access by `id` fits perfectly. On-demand billing means no idle cost and no capacity planning. Encrypted at rest; point-in-time recovery enabled in prod. |
| **CloudWatch + SNS** | Native, no extra agents. Free tier covers the 3 dashboards and 9 alarms used here. |

A request's life: API Gateway matches the route (e.g. `POST /items`), applies throttling, and invokes Lambda with the event. The handler validates input, writes to DynamoDB, writes one structured log line (`route`, `status`, `duration_ms`, `request_id`), and returns JSON. Any unexpected exception becomes a 500 response, is logged as `unhandled_error`, and is counted by the Lambda error alarm.

## 2. Trust: how GitHub deploys without AWS keys

```mermaid
sequenceDiagram
    autonumber
    participant J as GitHub job<br/>(environment: staging)
    participant G as GitHub OIDC provider
    participant S as AWS STS
    participant R as IAM role<br/>cicd-demo-gha-deploy-staging
    J->>G: request ID token (audience sts.amazonaws.com)
    G-->>J: signed JWT, sub = repo:Hung-00/aws-cicd-pipeline-demo:environment:staging
    J->>S: AssumeRoleWithWebIdentity(role, JWT)
    S->>S: verify signature, aud, and sub against the role's trust policy
    S-->>J: temporary credentials (expire within 1 hour)
    J->>R: terraform apply using those credentials
```

Key points:

- **No secrets in GitHub.** The repo only stores non-secret *variables* (account ID, region, bucket name). Credentials are minted per job and expire within an hour.
- **One role per environment.** Each deploy role trusts exactly one `sub`: `repo:Hung-00/aws-cicd-pipeline-demo:environment:<env>`. A job that is not running in the `prod` GitHub Environment cannot obtain prod credentials, even from a branch or a fork.
- **Scoped permissions.** A deploy role can write only resources named `cicd-demo-<env>-*` and only its own state file `aws-cicd-pipeline-demo/<env>/terraform.tfstate`. The read-only `plan` role is used for PR plans and drift detection.
- **Bootstrap is separate.** The OIDC provider, roles, and state bucket are created once by a human with admin rights (`infra/bootstrap`). The pipeline cannot change its own permissions.

## 3. Delivery: CI/CD flow

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant GH as GitHub
    participant CI as CI workflow
    participant CD as CD workflow
    participant AWS as AWS
    Dev->>GH: open pull request
    GH->>CI: trigger
    CI->>CI: ruff, pytest (coverage ≥ 90%)
    CI->>CI: terraform fmt / validate / tflint, Checkov
    CI->>AWS: terraform plan (read-only role) for dev, staging, prod
    CI-->>GH: plan posted as PR comment
    Dev->>GH: review and merge to main
    GH->>CD: trigger
    CD->>AWS: dev: plan → apply → smoke test
    CD->>AWS: staging: plan → apply → smoke test
    CD-->>Dev: waiting for approval (prod environment)
    Dev->>CD: approve
    CD->>AWS: prod: plan → apply → smoke test
```

Design rules the pipeline enforces:

- **Same artifact, promoted.** The same commit and the same Terraform module go to every environment; only `terraform.tfvars` differ. What passed staging is what reaches prod.
- **Fail fast, stop the line.** Each stage `needs` the previous one. A failing smoke test in dev stops the release before staging.
- **Smoke tests verify the deployed version.** `scripts/smoke_test.sh` checks `/health` returns the commit SHA just deployed, then does a full create/read/delete round-trip.
- **No overlapping applies.** `concurrency` groups serialize runs per environment and never cancel a running `terraform apply`.
- **Rollback = revert.** `git revert` the bad commit and merge; the pipeline redeploys the previous version through the same gates.

## 4. Environments and state

```mermaid
flowchart TB
    subgraph code[Same code]
        M[modules/service]
    end
    M --> DEV[envs/dev<br/>terraform.tfvars] --> S1[(state: dev)]
    M --> STG[envs/staging<br/>terraform.tfvars] --> S2[(state: staging)]
    M --> PRD[envs/prod<br/>terraform.tfvars] --> S3[(state: prod)]
    S1 & S2 & S3 --- B[S3 bucket tfstate-ACCOUNT-REGION<br/>versioned · encrypted · lockfile]
```

Separate state files mean a broken dev state cannot affect prod, and a `terraform destroy` in one environment touches nothing else. State is versioned in S3, so any past state can be restored; Terraform's native S3 lockfile prevents two applies at once.

## 5. Monitoring and alerting

| Signal | Source | Alarm |
|---|---|---|
| Lambda errors | `AWS/Lambda Errors` | > 0 in 5 min |
| Server errors | `AWS/ApiGateway 5xx` | > 2 in 5 min |
| Latency | `AWS/ApiGateway Latency p95` | above env threshold (dev 2000 ms, staging 1000 ms, prod 800 ms) in 2 of 3 periods |
| Errors in logs | Logs Insights query on the dashboard | (visual) |
| Infrastructure drift | weekly `drift.yml` | workflow fails |
| Cost | AWS Budget (bootstrap) | e-mail at 80% of $5 forecast |

Alarms send both ALARM and OK notifications, so recovery is visible too. `treat_missing_data = notBreaching` keeps idle environments quiet.

## 6. Security checklist

- No AWS access keys anywhere: OIDC only. The repo stores only non-secret variables.
- `.gitignore` excludes Terraform state, plans and `*.auto.tfvars`, which could contain sensitive values.
- Least-privilege Lambda role: four DynamoDB actions on one table.
- Encryption at rest: DynamoDB SSE, S3 state SSE; S3 public access fully blocked.
- API throttling per environment limits abuse and cost.
- Checkov scans the Terraform on every PR.
- Workflow `permissions` default to `contents: read`; `id-token: write` is granted only to jobs that need AWS.

## 7. Known trade-offs

- `ReadOnlyAccess` is attached to the pipeline roles so Terraform can refresh state. It is broader than strictly needed; a production setup would replace it with a hand-written read policy.
- API Gateway permissions are region-scoped, because HTTP API ARNs contain an ID, not a name.
- Bootstrap state is local (it creates the bucket the other states live in). Keep the file, or re-import resources if it is lost.
- Manual approval on `prod` requires GitHub Environment protection rules, available on public repositories (or paid plans for private ones).
