# AWS CI/CD Pipeline Demo

[![CI](https://github.com/Hung-00/aws-cicd-pipeline-demo/actions/workflows/ci.yml/badge.svg)](https://github.com/Hung-00/aws-cicd-pipeline-demo/actions/workflows/ci.yml)
[![CD](https://github.com/Hung-00/aws-cicd-pipeline-demo/actions/workflows/deploy.yml/badge.svg)](https://github.com/Hung-00/aws-cicd-pipeline-demo/actions/workflows/deploy.yml)

A production-style CI/CD pipeline for a serverless REST API on AWS:

- **GitHub Actions** for CI (lint, tests, IaC validation, security scan, PR plans) and CD (dev → staging → prod promotion with smoke tests).
- **Terraform** for all infrastructure, one reusable module, three environments with separate remote state.
- **Keyless auth**: GitHub OIDC → per-environment IAM roles. No AWS access keys are stored anywhere.
- **Monitoring**: CloudWatch dashboard, alarms (errors, 5xx, p95 latency) → SNS e-mail, structured JSON logs, X-Ray tracing.
- **Operations**: weekly drift detection, one-click teardown, budget alert. Runs inside the AWS free tier at demo traffic.

> Hướng dẫn cài đặt bằng tiếng Việt: [docs/SETUP.vi.md](docs/SETUP.vi.md)

## Architecture

```mermaid
flowchart LR
    dev([Developer]) -->|pull request| GH[GitHub]
    subgraph GHA[GitHub Actions]
        CI[CI<br/>ruff · pytest · tf validate<br/>tflint · checkov · plan]
        CD[CD<br/>dev → staging → prod<br/>apply + smoke test]
    end
    GH --> CI
    GH -->|merge to main| CD
    CD -->|OIDC AssumeRole<br/>per environment| IAM[IAM deploy role]
    IAM --> TF[(S3 Terraform state<br/>native locking)]

    subgraph AWS["AWS account (one stack per env)"]
        APIGW[API Gateway<br/>HTTP API] --> L[Lambda<br/>Python 3.12 · arm64]
        L --> DDB[(DynamoDB<br/>on-demand)]
        L -.logs/metrics/traces.-> CW[CloudWatch<br/>dashboard + alarms]
        APIGW -.access logs/metrics.-> CW
        CW --> SNS[SNS] --> mail([E-mail])
    end
    IAM --> AWS
    user([Client]) --> APIGW
```

### Pipeline flow

```mermaid
flowchart LR
    PR[Pull request] --> A[Lint + unit tests]
    PR --> B[terraform fmt / validate / tflint]
    PR --> C[Checkov scan]
    A & B --> P[terraform plan x3<br/>posted as PR comment]
    M[Merge to main] --> CI2[CI again] --> D[Deploy dev<br/>+ smoke test] --> S[Deploy staging<br/>+ smoke test] --> G{{Manual approval}} --> PROD[Deploy prod<br/>+ smoke test]
```

## Repository layout

```
app/
  src/handler.py           Lambda handler (Items CRUD API)
  tests/                   pytest unit tests (in-memory DynamoDB fake)
infra/
  bootstrap/               one-time: state bucket, OIDC provider, IAM roles, budget
  modules/service/         API GW + Lambda + DynamoDB + monitoring (reusable)
  envs/{dev,staging,prod}/ thin roots: backend config + per-env sizing (tfvars)
.github/workflows/
  ci.yml                   PR checks + plan comments
  deploy.yml               main → dev → staging → prod
  _deploy.yml              reusable deploy job (plan, apply, smoke test)
  destroy.yml              manual teardown of one environment
  drift.yml                weekly drift detection
scripts/smoke_test.sh      post-deploy health + CRUD check
```

## Environments

| | dev | staging | prod |
|---|---|---|---|
| Lambda memory | 128 MB | 256 MB | 256 MB |
| Log retention | 3 days | 7 days | 30 days |
| API throttle (rps / burst) | 5 / 10 | 10 / 20 | 20 / 40 |
| DynamoDB PITR backups | off | off | on |
| p95 latency alarm | 2000 ms | 1000 ms | 800 ms |
| Deploy gate | automatic | after dev passes | after staging + approval |

Each environment has its own Terraform state file, its own IAM deploy role, and its own GitHub Environment. The IAM trust policy only accepts OIDC tokens whose subject is `repo:Hung-00/aws-cicd-pipeline-demo:environment:<env>`, so a dev job physically cannot modify prod.

## Design decisions

**Terraform over CDK.** Terraform is declarative, cloud-agnostic, and the most common IaC tool in job postings; plans are easy to review as PR comments. CDK is great for TypeScript-heavy teams, but adds a synthesis step and a CloudFormation layer that hide what will change.

**Directory-per-environment over workspaces.** Each env is an explicit root with its own backend key and `terraform.tfvars`, so differences between environments are visible in code review and a mistaken `workspace select` cannot hit prod.

**Serverless stack.** API Gateway HTTP API + Lambda + DynamoDB on-demand costs nothing when idle, so three full environments can run 24/7 inside the free tier.

**Native S3 state locking** (`use_lockfile`, Terraform ≥ 1.10) instead of a DynamoDB lock table: one less resource to manage.

**Least privilege, pragmatically.** Deploy roles can write only to resources named `cicd-demo-<env>-*` (Lambda, DynamoDB, SNS, logs, alarms, IAM roles) and only their own state prefix. API Gateway ARNs carry no name, so that permission is region-scoped. Reads use the AWS-managed `ReadOnlyAccess` policy so Terraform refresh works.

## Monitoring

Per environment:

- **Dashboard** `cicd-demo-<env>`: request count / 4xx / 5xx, latency p50/p95/p99, Lambda invocations/errors/throttles/duration, DynamoDB capacity, and a Logs Insights table of recent errors.
- **Alarms** → SNS topic `cicd-demo-<env>-alarms` (set the `ALARM_EMAIL` repo variable to receive e-mails):
  - `lambda-errors` > 0 in 5 min
  - `api-5xx` > 2 in 5 min
  - `api-latency-p95` above the env threshold for 2 of 3 periods
- **Logs**: JSON structured (`route`, `status`, `duration_ms`, `request_id`), API Gateway access logs, X-Ray active tracing.
- **Drift detection**: `drift.yml` runs a refresh-only plan every Monday and fails if infrastructure was changed by hand.

## API

| Method | Path | Description |
|---|---|---|
| GET | `/health` | status, env, deployed git SHA |
| GET | `/items` | list items |
| POST | `/items` | create `{"name": "..."}` |
| GET | `/items/{id}` | get one |
| DELETE | `/items/{id}` | delete one |

## Setup

Full step-by-step guide (Vietnamese): [docs/SETUP.vi.md](docs/SETUP.vi.md). Short version:

1. **Bootstrap AWS** (once, admin credentials, e.g. in AWS CloudShell):
   ```bash
   cd infra/bootstrap
   terraform init && terraform apply   # optional: -var budget_email=you@example.com
   terraform output github_setup_commands
   ```
2. **Configure GitHub**: run the printed `gh variable set ...` commands (or add `AWS_ACCOUNT_ID`, `AWS_REGION`, `TF_STATE_BUCKET` under *Settings → Secrets and variables → Actions → Variables*). Optionally add `ALARM_EMAIL`.
3. **Create environments** `dev`, `staging`, `prod` under *Settings → Environments*; on `prod` enable **Required reviewers** for a manual approval gate.
4. **Push to main** (or re-run the CD workflow). The pipeline deploys dev → staging → prod and prints each API URL in the run summary.

Until step 2 is done, CI still runs and CD skips the AWS jobs with a notice, so the repo stays green.

## Cost

At demo traffic everything is inside the AWS free tier: Lambda (1M requests/month), API Gateway HTTP API (1M calls/month for 12 months), DynamoDB on-demand (25 GB), CloudWatch (10 alarms, 3 dashboards: this project uses 9 and 3). Expect **< $1/month**, mostly S3 state storage and any traffic beyond free tier. Set `budget_email` in the bootstrap to get an alert before spend passes $5.

## Teardown

1. Actions → **Destroy environment** → choose env, type its name to confirm. Repeat for `prod`, `staging`, `dev`.
2. Then remove the bootstrap stack (empty the state bucket first, it is versioned):
   ```bash
   aws s3api delete-objects --bucket <bucket> --delete "$(aws s3api list-object-versions --bucket <bucket> --query '{Objects: [Versions, DeleteMarkers][][].{Key: Key, VersionId: VersionId}}' --output json)"
   cd infra/bootstrap && terraform destroy
   ```

## Local development

```bash
make test        # unit tests + coverage
make lint        # ruff + terraform fmt
make validate    # terraform validate for all roots
make plan ENV=dev TF_STATE_BUCKET=tfstate-<account>-ap-southeast-1
```
