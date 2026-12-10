# Local helpers. CI runs the same commands.
ENV ?= dev
TF_DIR := infra/envs/$(ENV)
TF_STATE_BUCKET ?=
AWS_REGION ?= ap-southeast-1

.PHONY: test lint fmt validate init plan apply destroy smoke

test:            ## Run unit tests
	cd app && pytest --cov=src --cov-report=term-missing

lint:            ## Lint Python + check Terraform formatting
	cd app && ruff check . && ruff format --check .
	terraform fmt -check -recursive infra

fmt:             ## Auto-format everything
	cd app && ruff format .
	terraform fmt -recursive infra

validate:        ## terraform validate for every root
	for d in infra/bootstrap infra/envs/dev infra/envs/staging infra/envs/prod; do \
	  (cd $$d && terraform init -backend=false -input=false >/dev/null && terraform validate) || exit 1; \
	done

init:            ## terraform init for ENV (needs TF_STATE_BUCKET)
	cd $(TF_DIR) && terraform init -backend-config="bucket=$(TF_STATE_BUCKET)" -backend-config="region=$(AWS_REGION)"

plan: init       ## terraform plan for ENV
	cd $(TF_DIR) && terraform plan

apply: init      ## terraform apply for ENV
	cd $(TF_DIR) && terraform apply

destroy: init    ## terraform destroy for ENV
	cd $(TF_DIR) && terraform destroy

smoke:           ## Smoke test a deployed ENV
	./scripts/smoke_test.sh "$$(cd $(TF_DIR) && terraform output -raw api_url)"
