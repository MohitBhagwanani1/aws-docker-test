variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "us-east-1"
}

variable "aws_account_id" {
  description = "AWS Account ID (used for ECR URIs)"
  type        = string
}

variable "vpc_id" {
  description = "VPC ID to deploy into (default VPC)"
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs (at least 2 for ALB, same VPC)"
  type        = list(string)
}

variable "my_ip" {
  description = "Your public IP for SSH access (e.g., 1.2.3.4/32)"
  type        = string
}

variable "key_pair_name" {
  description = "Name of existing EC2 key pair for SSH"
  type        = string
  default     = "devops-key"
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t2.micro"
}

variable "ami_id" {
  description = "Ubuntu 24.04 LTS AMI ID (region-specific). Find at: https://cloud-images.ubuntu.com/locator/ec2/"
  type        = string
  # us-east-1 Ubuntu 24.04 LTS amd64 — update if needed
  default     = "ami-0f9de6e2d2f067fca"
}
