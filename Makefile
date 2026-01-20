SHELL := /usr/bin/env bash

# -----------------------------------------------------------------------------
# Repo: Terraform AWS Network Infrastructure (Self-managed services oriented)
# Focus: VPC/Subnets/IGW/NAT/Routes/SG/VPC Endpoints/DB Subnet Group + Bastion(SSM)
# Backend: S3 (S3 native locking via use_lockfile=true)
# -----------------------------------------------------------------------------

# -----------------------------
# 사용자 설정
# -----------------------------
ENV   ?= dev
STACK ?= 00-network

# Terraform 공통 옵션(필요 시 추가)
TF_ARGS ?= -compact-warnings

# versions.tf 단일 소스(템플릿)
VERSIONS_TEMPLATE ?= templates/versions.tf

# Remote backend settings (S3 native locking)
STATE_REGION     := $(or $(STATE_REGION),ap-northeast-2)
STATE_BUCKET     := $(or $(STATE_BUCKET),enc-tfstate)
STATE_KEY_PREFIX := $(or $(STATE_KEY_PREFIX),enc-iac)


# stacks/<env>/env.tfvars가 있으면 그 값을 자동으로 우선 적용
# (jq 없이 sed로 단순 파싱)
ifneq (,$(wildcard stacks/$(ENV)/env.tfvars))
STATE_BUCKET     := $(or $(shell sed -nE 's/^\s*state_bucket\s*=\s*"([^"]+)".*/\1/p' stacks/$(ENV)/env.tfvars | head -n 1),$(STATE_BUCKET))
STATE_REGION     := $(or $(shell sed -nE 's/^\s*state_region\s*=\s*"([^"]+)".*/\1/p' stacks/$(ENV)/env.tfvars | head -n 1),$(STATE_REGION))
STATE_KEY_PREFIX := $(or $(shell sed -nE 's/^\s*state_key_prefix\s*=\s*"([^"]+)".*/\1/p' stacks/$(ENV)/env.tfvars | head -n 1),$(STATE_KEY_PREFIX))
endif

# Stack/Backend 디렉토리
STACK_DIR := stacks/$(ENV)/$(STACK)
BOOT_DIR  := stacks/bootstrap-backend

# env.tfvars는 stack 디렉토리 기준 ../env.tfvars 경로로 참조
ENV_TFVARS := -var-file=../env.tfvars

# Terraform 실행 래퍼
TF_STACK := terraform -chdir=$(STACK_DIR)
TF_BOOT  := terraform -chdir=$(BOOT_DIR)

# Stack 순서(기본)
STACK_ORDER := 00-network 10-security 20-endpoints 30-db 40-bastion

.PHONY: help whoami env-init versions-gen versions-clean         init init-upgrade plan apply apply-auto destroy refresh         plan-all apply-all         backend-bootstrap backend-destroy         fmt check check-ci lint lint-all clean graph plan-json

help:
	@echo '사용법:'
	@echo ''
	@echo '  (1) 1회성 backend bootstrap:'
	@echo '      make env-init ENV=dev'
	@echo '      aws-vault exec <profile> -- make backend-bootstrap ENV=dev'
	@echo ''
	@echo '  (2) 일상 운영(스택 단위):'
	@echo '      aws-vault exec <profile> -- make plan  ENV=dev STACK=00-network'
	@echo '      aws-vault exec <profile> -- make apply ENV=dev STACK=00-network'
	@echo ''
	@echo '      # Gateway VPC Endpoint(S3/DynamoDB)는 00-network에 기본 포함'
	@echo '      # Interface VPC Endpoint는 20-endpoints에서 enable_interface_endpoints=true 설정 시 생성(기본 OFF)'
	@echo ''
	@echo '  (3) 품질 체크:'
	@echo '      make check       # fmt check (로컬 친화; rc=3은 오류 아님)'
	@echo '      make check-ci    # CI용 엄격 check'
	@echo '      make fmt         # fmt 적용'
	@echo '      make lint-all    # tflint'
	@echo ''
	@echo '  (4) 그래프/감사:'
	@echo '      aws-vault exec <profile> -- make graph ENV=dev STACK=00-network'
	@echo '      aws-vault exec <profile> -- make plan-json ENV=dev STACK=00-network'
	@echo ''
	@echo '  (5) backend 원복(주의):'
	@echo '      aws-vault exec <profile> -- make backend-destroy ENV=dev STATE_BUCKET=enc-tfstate FORCE=1'
	@echo ''

whoami:
	@aws sts get-caller-identity

env-init:
	@# stacks/<env>/env.tfvars가 없으면 example로 생성 (1회)
	@if [ ! -f stacks/$(ENV)/env.tfvars ]; then \
	  cp stacks/$(ENV)/env.tfvars.example stacks/$(ENV)/env.tfvars; \
	  echo "Created stacks/$(ENV)/env.tfvars from example. (var.env 프롬프트 방지를 위해 env 값 포함)"; \
	  echo "NOTE: state_bucket/state_key_prefix 값을 조직 표준에 맞게 수정하세요."; \
	else \
	  echo "stacks/$(ENV)/env.tfvars already exists. Skipping."; \
	fi

# -----------------------------------------------------------------------------
# versions.tf 단일 관리(템플릿 → 각 디렉토리로 복제)
# -----------------------------------------------------------------------------
versions-gen:
	@# 실행권한(chmod) 혼동을 없애기 위해, 별도 스크립트 없이 Makefile에서 직접 처리합니다.
	@# 원칙: templates/versions.tf 를 '단일 소스'로 두고, 각 스택 디렉토리(루트 모듈)에 versions.tf를 동일하게 복제합니다.
	@set -e; \
	  tmpl="$(VERSIONS_TEMPLATE)"; \
	  if [ ! -f "$$tmpl" ]; then \
	    echo "ERROR: $$tmpl not found"; exit 2; \
	  fi; \
	  echo "==> Sync versions.tf from $$tmpl"; \
	  # 1) bootstrap-backend (스택 깊이가 1) \
	  if [ -d "stacks/bootstrap-backend" ]; then \
	    cp "$$tmpl" "stacks/bootstrap-backend/versions.tf"; \
	  fi; \
	  # 2) stacks/<env>/<stack> (모든 ENV/STACK 루트 모듈) \
	  find stacks -mindepth 2 -maxdepth 2 -type d | while read -r d; do \
	    if ls "$$d"/*.tf >/dev/null 2>&1; then \
	      cp "$$tmpl" "$$d/versions.tf"; \
	    fi; \
	  done; \
	  echo "OK: versions.tf synced"

versions-clean:
	@# 필요 시(점검/정리) 모든 versions.tf 제거
	@find stacks -name versions.tf -type f -print -delete || true


# -----------------------------------------------------------------------------
# Stack init/plan/apply
# -----------------------------------------------------------------------------
init: versions-gen
	@$(TF_STACK) init -upgrade=false \
	  -backend-config="bucket=$(STATE_BUCKET)" \
	  -backend-config="key=$(STATE_KEY_PREFIX)/$(ENV)/$(STACK).tfstate" \
	  -backend-config="region=$(STATE_REGION)" \
	  -backend-config="use_lockfile=true" \
	  -reconfigure

init-upgrade: versions-gen
	@$(TF_STACK) init -upgrade \
	  -backend-config="bucket=$(STATE_BUCKET)" \
	  -backend-config="key=$(STATE_KEY_PREFIX)/$(ENV)/$(STACK).tfstate" \
	  -backend-config="region=$(STATE_REGION)" \
	  -backend-config="use_lockfile=true" \
	  -reconfigure

plan: init
	@$(TF_STACK) plan $(ENV_TFVARS) $(TF_ARGS)

apply: init
	@$(TF_STACK) apply $(ENV_TFVARS) $(TF_ARGS)

apply-auto: init
	@$(TF_STACK) apply -auto-approve $(ENV_TFVARS) $(TF_ARGS)

destroy: init
	@$(TF_STACK) destroy $(ENV_TFVARS) $(TF_ARGS)

refresh: init
	@$(TF_STACK) apply -refresh-only $(ENV_TFVARS) $(TF_ARGS)

plan-all:
	@for s in $(STACK_ORDER); do \
	  echo "==> PLAN $(ENV)/$$s"; \
	  $(MAKE) plan ENV=$(ENV) STACK=$$s; \
	done

apply-all:
	@for s in $(STACK_ORDER); do \
	  echo "==> APPLY $(ENV)/$$s"; \
	  $(MAKE) apply ENV=$(ENV) STACK=$$s; \
	done

# -----------------------------------------------------------------------------
# Backend bootstrap (tfstate 전용 버킷 생성)
# -----------------------------------------------------------------------------
backend-bootstrap: versions-gen
	@STATE_BUCKET="$(STATE_BUCKET)" STATE_REGION="$(STATE_REGION)" ./scripts/backend-bootstrap.sh

backend-destroy: versions-gen
	@if [ "$(FORCE)" != "1" ]; then \
	  echo "ERROR: 정말 삭제하려면 FORCE=1을 지정하세요. 예) make backend-destroy ENV=dev STATE_BUCKET=enc-tfstate FORCE=1"; \
	  exit 2; \
	fi
	@$(TF_BOOT) init -upgrade=false -reconfigure
	@$(TF_BOOT) destroy -auto-approve \
	  -var="state_bucket=$(STATE_BUCKET)" \
	  -var="state_region=$(STATE_REGION)"
	@echo "NOTE: 버킷이 비어있지 않으면 삭제가 실패할 수 있습니다. 필요 시 ./scripts/empty-s3-bucket.sh <bucket> 실행"

# -----------------------------------------------------------------------------
# 품질 체크
# -----------------------------------------------------------------------------
fmt:
	terraform fmt -recursive

check: versions-gen
	@# terraform fmt exit codes: 0=OK, 3=변경 필요, 1=에러
	@terraform fmt -check -recursive; rc=$$?; \
	if [ $$rc -eq 3 ]; then \
	  echo ""; \
	  echo "INFO: terraform fmt가 필요합니다. (rc=3)"; \
	  echo "      아래 파일들을 fmt 하세요: make fmt"; \
	  echo ""; \
	  terraform fmt -check -recursive 2>/dev/null || true; \
	  exit 0; \
	elif [ $$rc -eq 0 ]; then \
	  echo "OK: terraform fmt"; \
	  exit 0; \
	else \
	  echo ""; \
	  echo "ERROR: terraform fmt 실패(rc=$$rc). 문법 에러 가능성이 큽니다."; \
	  echo ""; \
	  exit $$rc; \
	fi

check-ci: versions-gen
	terraform fmt -check -recursive

lint: versions-gen
	@command -v tflint >/dev/null 2>&1 || (echo "tflint not found. Install tflint first."; exit 2)
	tflint --init
	tflint

lint-all: versions-gen
	@command -v tflint >/dev/null 2>&1 || (echo "tflint not found. Install tflint first."; exit 2)
	tflint --init
	@# modules + stacks/*/* 디렉토리를 순회하며 tflint 실행
	@set -e; \
	for d in $$(find modules stacks -mindepth 2 -maxdepth 2 -type d); do \
	  if ls $$d/*.tf >/dev/null 2>&1; then \
	    echo "==> tflint $$d"; \
	    (cd $$d && tflint); \
	  fi; \
	done

# -----------------------------------------------------------------------------
# Graph / Audit helpers
# -----------------------------------------------------------------------------
graph: init
	@mkdir -p artifacts
	@$(TF_STACK) graph > artifacts/$(ENV)-$(STACK).dot
	@echo "Wrote artifacts/$(ENV)-$(STACK).dot"
	@echo "Render (optional): dot -Tsvg artifacts/$(ENV)-$(STACK).dot > artifacts/$(ENV)-$(STACK).svg"

plan-json: init
	@mkdir -p artifacts
	@$(TF_STACK) plan $(ENV_TFVARS) $(TF_ARGS) -out=artifacts/$(ENV)-$(STACK).plan.out
	@$(TF_STACK) show -json artifacts/$(ENV)-$(STACK).plan.out > artifacts/$(ENV)-$(STACK).plan.json
	@echo "Wrote artifacts/$(ENV)-$(STACK).plan.out and artifacts/$(ENV)-$(STACK).plan.json"

# -----------------------------------------------------------------------------
# Clean
# -----------------------------------------------------------------------------
clean:
	@# .terraform, plan artifacts, local state 등 제거(원복 아님)
	rm -rf artifacts || true
	find stacks modules -name ".terraform" -type d -prune -exec rm -rf {} + || true
	find stacks modules -name ".terraform.lock.hcl" -type f -delete || true
	find stacks -name "terraform.tfstate*" -type f -delete || true
