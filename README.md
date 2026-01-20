# Terraform AWS 네트워크 인프라 (Final v1.0)

이 저장소는 **네트워크 중심(VPC/Subnet/IGW/NAT/Route/SG/VPC Endpoint/DB Subnet Group + Bastion(SSM only))** Terraform 코드입니다.  
상위 서비스(예: Kubernetes, DB, Registry 등)는 **Self-managed(EC2 instance target)** 전제로, 본 repo는 그 기반이 되는 **네트워크/보안 가드레일**을 제공합니다.

- 기본 리전: `ap-northeast-2`
- 기본 Multi-AZ: `a,c` (환경별 `env.tfvars`에서 조정)
- Terraform: `>= 1.14.0`
- AWS Provider: `~> 6.0`
- Remote state: S3 backend + **S3 native locking(`use_lockfile=true`)**
- Bastion: **SSM only** (인바운드 SSH 0). 필요 시 break-glass 절차로 임시 SG 수동 부착

## 디렉토리 구조

- `modules/`
  - `vpc/`, `subnets/`, `igw/`, `nat/`, `routing/`, `security-groups/`, `vpc-endpoints/`, `db-subnet-group/`, `ec2-instance/`
- `stacks/`
  - `bootstrap-backend/` : tfstate 전용 S3 버킷 생성(1회)
  - `dev/`, `prod/` : 환경별 스택
    - `00-network` : VPC/Subnet/IGW/NAT/Route + **Gateway VPC Endpoint(S3/DynamoDB 기본 포함)**
    - `10-security` : SG 등 보안
    - `20-endpoints` : **Interface VPC Endpoint(기본 OFF)**
    - `30-db` : DB subnet group
    - `40-bastion` : Bastion(SSM only)

## 운영 흐름(권장)

### 0) aws-vault 사용(MFA/STS)
```bash
aws-vault exec <profile> -- aws sts get-caller-identity
```

### 1) 환경 파일 생성(1회)
```bash
make env-init ENV=dev
# stacks/dev/env.tfvars 생성됨 → STATE_BUCKET 등 값 수정
```

### 2) backend bootstrap(1회)
- 버킷이 이미 존재하는 경우에도, bootstrap이 자동으로 import 후 적용되도록 구성했습니다.
```bash
aws-vault exec <profile> -- make backend-bootstrap ENV=dev
```

### 3) 네트워크부터 단계 적용
```bash
aws-vault exec <profile> -- make plan  ENV=dev STACK=00-network
aws-vault exec <profile> -- make apply ENV=dev STACK=00-network

aws-vault exec <profile> -- make plan  ENV=dev STACK=10-security
aws-vault exec <profile> -- make apply ENV=dev STACK=10-security
```

### 4) Interface Endpoint는 기본 OFF (필요 시 ON)
- `stacks/dev/20-endpoints/env.tfvars` 또는 `stacks/dev/env.tfvars`에서 아래 값 설정:
  - `enable_interface_endpoints = true`
  - `interface_services = ["ecr.api","ecr.dkr","logs","sts"]` 등

```bash
aws-vault exec <profile> -- make plan  ENV=dev STACK=20-endpoints
aws-vault exec <profile> -- make apply ENV=dev STACK=20-endpoints
```

## 품질 체크
```bash
make check        # fmt check (로컬 친화; rc=3은 오류 아님)
make check-ci     # CI용 엄격 check
make fmt          # fmt 적용
make lint-all     # tflint
```

## 유용한 디버깅
```bash
aws-vault exec <profile> -- make graph ENV=dev STACK=00-network
aws-vault exec <profile> -- make plan-json ENV=dev STACK=00-network
```

## Break-glass(비상 SSH) 절차
- 문서: `docs/runbooks/break-glass-ssh.md`
