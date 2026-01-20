output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.this.id
}

output "private_ip" {
  description = "Instance private IP"
  value       = aws_instance.this.private_ip
}

output "public_ip" {
  description = "Instance public IP (if any)"
  value       = aws_instance.this.public_ip
}

output "public_dns" {
  description = "Instance public DNS name (if any)"
  value       = aws_instance.this.public_dns
}

output "availability_zone" {
  description = "Instance availability zone"
  value       = aws_instance.this.availability_zone
}

output "ssm_instance_profile" {
  description = "Instance profile name attached to the instance"
  value       = try(aws_iam_instance_profile.ssm[0].name, null)
}

output "security_group_ids" {
  description = "Security group IDs attached to the instance"
  value       = aws_instance.this.vpc_security_group_ids
}
