locals {
  # backend 관련 변수들을 "사용"한 것으로 처리하여 경고/린트 노이즈를 줄입니다.
  # (terraform init backend-config 값은 Makefile에서 주입하지만, env.tfvars에 함께 들어오는 경우가 있어 선언/참조를 유지합니다.)
  _backend_settings = {
    bucket     = var.state_bucket
    region     = var.state_region
    key_prefix = var.state_key_prefix
    azs        = var.azs
  }
}

# 00-network 스택의 출력값(VPC/서브넷 등)을 참조합니다.
data "terraform_remote_state" "network" {
  backend = "s3"
  config = {
    bucket  = var.state_bucket
    key     = "${var.state_key_prefix}/${var.env}/00-network.tfstate"
    region  = var.state_region
    encrypt = true
  }
}

locals {
  tags = merge(var.tags, {
    Environment = var.env
    Project     = var.project
  })

  # bastion을 배치할 서브넷 키(예: "public-a")에 해당하는 subnet id
  public_subnet_id = data.terraform_remote_state.network.outputs.subnet_ids[var.bastion_subnet_key]

  # Org-standard IAM names for bastion (필요 시 스택 변수로 override 가능)
  bastion_iam_role_name             = "${var.project}-${var.env}-bastion-ssm-role"
  bastion_iam_instance_profile_name = "${var.project}-${var.env}-bastion-ssm-profile"
}

# ---------------------------------------------------------------------------
# Bastion 보안그룹 (SSM only 기본)
# - 기본적으로 인바운드(SSH 등)를 허용하지 않습니다.
# - 아웃바운드는 운영 편의상 전체 허용(필요 시 제한 가능)
# - Break-glass 상황에서는 운영자가 임시 SG를 콘솔/CLI로 수동 부착하여 SSH 접근을 허용합니다.
# ---------------------------------------------------------------------------
resource "aws_security_group" "bastion" {
  count       = var.bastion_security_group_id == null ? 1 : 0
  name_prefix = "${var.name}-bastion-"
  description = "Bastion SG (SSM only, no ingress by default)"
  vpc_id      = data.terraform_remote_state.network.outputs.vpc_id

  # ingress 없음: SSM only

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.tags
}

locals {
  # 외부에서 SG를 주입하지 않으면, 위에서 생성한 SG를 사용합니다.
  bastion_sg_id  = var.bastion_security_group_id != null ? var.bastion_security_group_id : try(aws_security_group.bastion[0].id, null)
  bastion_sg_ids = compact([local.bastion_sg_id])
}

module "bastion" {
  source = "../../../modules/ec2-instance"

  name      = "${var.name}-bastion-a"
  subnet_id = local.public_subnet_id

  vpc_security_group_ids      = local.bastion_sg_ids
  associate_public_ip_address = true

  # EIP는 선택 사항
  allocate_eip      = var.allocate_eip
  eip_allocation_id = var.eip_allocation_id

  instance_type = var.instance_type

  # SSM-only enforced
  key_name   = null
  enable_ssm = true

  iam_role_name               = local.bastion_iam_role_name
  iam_instance_profile_name   = local.bastion_iam_instance_profile_name
  iam_path                    = var.iam_path
  iam_permissions_boundary_arn = var.iam_permissions_boundary_arn
  iam_policy_arns             = var.iam_policy_arns
  attach_ssm_managed_policy   = var.attach_ssm_managed_policy

  ami_id           = var.ami_id
  root_volume_size = var.root_volume_size

  tags = local.tags
}
