terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# ---------------------------------------------------------
# AMAZON LINUX 2023 AMI
# ---------------------------------------------------------

data "aws_ami" "amazon_linux" {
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
}

# ---------------------------------------------------------
# VPC
# ---------------------------------------------------------

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "TKH-Final-Capstone-VPC"
  }
}

# ---------------------------------------------------------
# VPC FLOW LOGS
# ---------------------------------------------------------

# CloudWatch encrypts log data by default.
# Customer-managed KMS encryption is outside this lab's scope.
#tfsec:ignore:aws-cloudwatch-log-group-customer-key
resource "aws_cloudwatch_log_group" "vpc_flow_logs" {
  name              = "/aws/vpc/tkh-final-capstone-flow-logs"
  retention_in_days = 30
}

# Trust policy allowing the VPC Flow Logs service
# to assume the IAM role.
data "aws_iam_policy_document" "flow_logs_assume_role" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }

    actions = [
      "sts:AssumeRole"
    ]
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "tkh-vpc-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume_role.json
}

# AWS VPC Flow Logs requires CloudWatch Logs permissions.
# The wildcard is intentionally required for dynamically
# created CloudWatch log streams.
data "aws_iam_policy_document" "flow_logs_policy" {

  #tfsec:ignore:aws-iam-no-policy-wildcards
  statement {
    effect = "Allow"

    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams"
    ]

    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  name   = "tkh-vpc-flow-logs-policy"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs_policy.json
}

resource "aws_flow_log" "main" {
  iam_role_arn         = aws_iam_role.flow_logs.arn
  log_destination      = aws_cloudwatch_log_group.vpc_flow_logs.arn
  log_destination_type = "cloud-watch-logs"
  traffic_type         = "ALL"
  vpc_id               = aws_vpc.main.id

  depends_on = [
    aws_iam_role_policy.flow_logs
  ]
}

# ---------------------------------------------------------
# PUBLIC SUBNET
# ---------------------------------------------------------

resource "aws_subnet" "public" {
  vpc_id     = aws_vpc.main.id
  cidr_block = "10.0.1.0/24"

  # Do not automatically assign public IPs to every
  # resource placed in this subnet.
  map_public_ip_on_launch = false

  tags = {
    Name = "TKH-Public-Subnet"
  }
}

# ---------------------------------------------------------
# INTERNET GATEWAY
# ---------------------------------------------------------

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "TKH-Internet-Gateway"
  }
}

# ---------------------------------------------------------
# ROUTE TABLE
# ---------------------------------------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "TKH-Public-Route-Table"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# ---------------------------------------------------------
# SECURITY GROUP
# ---------------------------------------------------------

resource "aws_security_group" "web" {
  name        = "tkh-web-security-group"
  description = "Allow public HTTP and restricted SSH access"
  vpc_id      = aws_vpc.main.id

  # Public HTTP access is specifically required by the lab.
  #tfsec:ignore:aws-ec2-no-public-ingress-sgr
  ingress {
    description = "Allow HTTP from the internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # SSH is restricted to the home IP supplied
  # through the home_ip variable.
  ingress {
    description = "Allow SSH only from home IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.home_ip]
  }

  # Outbound internet access is needed for package
  # installation during instance bootstrap.
  #tfsec:ignore:aws-ec2-no-public-egress-sgr
  egress {
    description = "Allow outbound internet traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "TKH-Web-Security-Group"
  }
}

# ---------------------------------------------------------
# EC2 WEB SERVER
# ---------------------------------------------------------

# A public IP is intentionally required for the capstone
# web server to be reachable from the internet.
#tfsec:ignore:aws-ec2-no-public-ip
resource "aws_instance" "web" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]

  associate_public_ip_address = true

  # Encrypt the root EBS volume.
  root_block_device {
    encrypted = true
  }

  # Require IMDSv2.
  metadata_options {
    http_tokens = "required"
  }

  # Install and start Apache.
  user_data = <<-EOF
              #!/bin/bash
              yum install -y httpd
              systemctl enable httpd
              systemctl start httpd
              EOF

  tags = {
    Name = "TKH-Final-Capstone-WebServer"
  }
}