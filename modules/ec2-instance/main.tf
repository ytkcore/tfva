# -----------------------------------------------------------------------------
# EC2 Instance 모듈
# - Self-managed 환경에서 운영자가 직접 제어하는 인스턴스(예: Bastion)를 배포합니다.
# - 현재 배포판은 'SSM only'를 기본 원칙으로 하며, SSH 인바운드는 기본 비활성입니다.
# - Break-glass 절차는 운영 중 긴급 상황에서만 임시 SG를 수동 부착하여 SSH 접근을 허용하는 방식입니다.
# -----------------------------------------------------------------------------

locals {
  base_tags = merge(var.tags, {
    Name = var.name
  })
}

# Default AMI: Amazon Linux 2023 (x86_64)
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

locals {
  effective_ami_id = coalesce(var.ami_id, data.aws_ami.al2023.id)

  # Org-standard IAM naming knobs (overrideable)
  effective_iam_role_name             = coalesce(var.iam_role_name, "${var.name}-ssm-role")
  effective_iam_instance_profile_name = coalesce(var.iam_instance_profile_name, "${var.name}-ssm-profile")

  # Least-privilege baseline for Session Manager:
  # - Prefer AWS managed policy unless your org provides an equivalent custom policy set.
  effective_policy_arns = concat(
    var.attach_ssm_managed_policy ? ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"] : [],
    var.iam_policy_arns
  )
}

# Optional SSM role/profile
resource "aws_iam_role" "ssm" {
  count = var.enable_ssm ? 1 : 0

  name               = local.effective_iam_role_name
  path               = var.iam_path
  permissions_boundary = var.iam_permissions_boundary_arn

  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json

  tags = local.base_tags
}

data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

# Attach policies to the instance role
resource "aws_iam_role_policy_attachment" "ssm_attachments" {
  for_each = var.enable_ssm ? { for arn in local.effective_policy_arns : arn => arn } : {}

  role       = aws_iam_role.ssm[0].name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "ssm" {
  count = var.enable_ssm ? 1 : 0

  name = local.effective_iam_instance_profile_name
  path = var.iam_path
  role = aws_iam_role.ssm[0].name

  tags = local.base_tags
}

resource "aws_instance" "this" {
  ami           = local.effective_ami_id
  instance_type = var.instance_type
  subnet_id     = var.subnet_id

  vpc_security_group_ids      = var.vpc_security_group_ids
  associate_public_ip_address = var.associate_public_ip_address

  key_name = var.key_name

  iam_instance_profile = var.enable_ssm ? aws_iam_instance_profile.ssm[0].name : null

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
    encrypted   = true
  }

  user_data                   = var.user_data
  user_data_replace_on_change = true

  tags = local.base_tags
}


# Optional Elastic IP for stable ingress (e.g., Bastion)
resource "aws_eip" "this" {
  count  = (var.allocate_eip && var.eip_allocation_id == null) ? 1 : 0
  domain = "vpc"

  tags = merge(local.base_tags, {
    Name = "${var.name}-eip"
  })
}

resource "aws_eip_association" "this" {
  count         = var.allocate_eip ? 1 : 0
  instance_id   = aws_instance.this.id
  allocation_id = coalesce(var.eip_allocation_id, try(aws_eip.this[0].id, null))
}
