variable "region" {
  type = string
}

variable "env" {
  type = string
}

variable "project" {
  type = string
}

variable "name" {
  type = string
}

variable "tags" {
  type = map(string)
}

# Remote state settings (shared via stacks/<env>/env.tfvars)
variable "state_bucket" {
  type        = string
  description = "Remote state S3 bucket (used by terraform_remote_state)."
  default     = null
}

variable "state_region" {
  type        = string
  description = "Remote state region (used by terraform_remote_state)."
  default     = null
}

variable "state_key_prefix" {
  type        = string
  description = "Remote state key prefix (used by terraform_remote_state)."
  default     = null
}

# Bastion settings
variable "bastion_subnet_key" {
  description = "Key in network stack output subnet_ids map (e.g., public-a)."
  type        = string
  default     = "public-a"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}
variable "ami_id" {
  description = "Optional AMI ID override."
  type        = string
  default     = null
}

variable "root_volume_size" {
  description = "Root volume size (GiB)."
  type        = number
  default     = 20
}

variable "iam_path" {
  type        = string
  description = "IAM path for bastion instance role/profile."
  default     = "/"
}

variable "iam_permissions_boundary_arn" {
  type        = string
  description = "Optional permissions boundary ARN for the bastion role."
  default     = null
}

variable "iam_policy_arns" {
  type        = list(string)
  description = "Additional IAM policy ARNs to attach to the bastion role."
  default     = []
}

variable "attach_ssm_managed_policy" {
  type        = bool
  description = "Attach AmazonSSMManagedInstanceCore."
  default     = true
}

variable "allocate_eip" {
  type        = bool
  description = "If true, allocate/associate an Elastic IP for the Bastion (recommended for stable access)."
  default     = true
}

variable "eip_allocation_id" {
  type        = string
  description = "Existing EIP allocation id to associate (optional). If null and allocate_eip=true, a new EIP is created."
  default     = null
}

variable "azs" {
  type        = list(string)
  description = "Multi-AZ 사용 목록 (예: [\"ap-northeast-2a\",\"ap-northeast-2c\"]). env.tfvars에서 공통으로 주입됩니다."
  default     = ["ap-northeast-2a", "ap-northeast-2c"]
}

variable "bastion_security_group_id" {
  type        = string
  description = "Bastion에 적용할 SG ID를 외부에서 주입할 때 사용합니다. null이면 bastion 스택에서 기본 SG를 생성합니다."
  default     = null
}

