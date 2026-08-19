variable "aws_region" {
  description = "AWS region for the capstone"
  type        = string
  default     = "us-east-1"
}

variable "home_ip" {
  description = "Home public IP address allowed to use SSH, in /32 format"
  type        = string
}