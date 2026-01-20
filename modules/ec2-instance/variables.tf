variable "name" {
  description = "Name prefix for the instance (Name tag will include this)."
  type        = string
}

variable "subnet_id" {
  description = "Subnet ID to place the instance."
  type        = string
}

variable "vpc_security_group_ids" {
  description = "Security group IDs to attach."
  type        = list(string)
  default     = []
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.micro"
}

variable "ami_id" {
  description = "AMI ID. If null, uses latest Amazon Linux 2023 (x86_64) in the region."
  type        = string
  default     = null
}

variable "associate_public_ip_address" {
  description = "Whether to associate a public IP. For bastion in public subnet, typically true."
  type        = bool
  default     = true
}



variable "allocate_eip" {
  type        = bool
  description = "If true, allocate (or associate) an Elastic IP to the instance. Useful for Bastion stable ingress."
  default     = false
}

variable "eip_allocation_id" {
  type        = string
  description = "Existing Elastic IP allocation ID to associate (optional). If null and allocate_eip=true, a new EIP is created."
  default     = null
}
variable "key_name" {
  description = "EC2 Key Pair name for SSH. If null, no key is attached (recommended when using SSM Session Manager)."
  type        = string
  default     = null
}

variable "enable_ssm" {
  description = "If true, create and attach an IAM instance profile with AmazonSSMManagedInstanceCore."
  type        = bool
  default     = true
}

variable "root_volume_size" {
  description = "Root EBS volume size (GiB)."
  type        = number
  default     = 20
}

variable "user_data" {
  description = "Optional user_data script."
  type        = string
  default     = null
}

variable "tags" {
  description = "Additional tags."
  type        = map(string)
  default     = {}
}

variable "iam_role_name" {
  type        = string
  description = "Custom IAM role name for the instance (when enable_ssm=true). If null, a standard name based on var.name is used."
  default     = null
}

variable "iam_instance_profile_name" {
  type        = string
  description = "Custom IAM instance profile name (when enable_ssm=true). If null, a standard name based on var.name is used."
  default     = null
}

variable "iam_path" {
  type        = string
  description = "IAM path for role and instance profile."
  default     = "/"
}

variable "iam_permissions_boundary_arn" {
  type        = string
  description = "Optional permissions boundary ARN for the IAM role."
  default     = null
}

variable "iam_policy_arns" {
  type        = list(string)
  description = "Additional IAM policy ARNs to attach to the IAM role (when enable_ssm=true)."
  default     = []
}

variable "attach_ssm_managed_policy" {
  type        = bool
  description = "Attach AmazonSSMManagedInstanceCore (recommended). Set false only if you supply equivalent least-privilege policies via iam_policy_arns."
  default     = true
}
