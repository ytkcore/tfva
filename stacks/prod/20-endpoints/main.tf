locals {
  # backend 관련 변수들을 "사용"한 것으로 처리하여 경고/린트 노이즈를 줄입니다.
  _backend_settings = {
    bucket     = var.state_bucket
    region     = var.state_region
    key_prefix = var.state_key_prefix
    azs        = var.azs
  }
}

# 00-network 스택의 출력값(VPC/서브넷/라우팅 정보)을 참조합니다.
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

  subnet_ids_by_tier = data.terraform_remote_state.network.outputs.subnet_ids_by_tier

  interface_subnet_ids = flatten([
    for t in var.interface_subnet_tiers : lookup(local.subnet_ids_by_tier, t, [])
  ])
}

resource "aws_security_group" "vpce" {
  count       = var.enable_interface_endpoints && var.vpce_security_group_id == null ? 1 : 0
  name_prefix = "${var.name}-vpce-"
  description = "Interface VPC Endpoint SG (443 from VPC CIDR)"
  vpc_id      = data.terraform_remote_state.network.outputs.vpc_id

  ingress {
    description = "HTTPS from VPC CIDR"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [data.terraform_remote_state.network.outputs.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.tags
}

locals {
  vpce_sg_id  = var.vpce_security_group_id != null ? var.vpce_security_group_id : try(aws_security_group.vpce[0].id, null)
  vpce_sg_ids = var.enable_interface_endpoints ? compact([local.vpce_sg_id]) : []
}

module "endpoints" {
  source = "../../../modules/vpc-endpoints"

  name                       = var.name
  region                     = var.region
  vpc_id                     = data.terraform_remote_state.network.outputs.vpc_id
  enable_interface_endpoints = var.enable_interface_endpoints

  interface_services   = var.interface_services
  interface_subnet_ids = local.interface_subnet_ids
  security_group_ids   = local.vpce_sg_ids

  tags = local.tags
}
