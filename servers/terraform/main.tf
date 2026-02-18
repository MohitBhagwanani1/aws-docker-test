terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# =============================================================================
# DATA SOURCES
# =============================================================================

data "aws_vpc" "selected" {
  id = var.vpc_id
}

# =============================================================================
# SECURITY GROUPS
# =============================================================================

# ALB Security Group — allows HTTP/HTTPS from the internet
resource "aws_security_group" "alb_sg" {
  name        = "alb-sg"
  description = "Allow HTTP/HTTPS inbound to ALB"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from internet"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "alb-sg" }
}

# EC2 Security Group — allows SSH from deployer IP, service ports from ALB only
resource "aws_security_group" "ec2_sg" {
  name        = "ec2-sg"
  description = "Allow SSH from my IP, service ports from ALB"
  vpc_id      = var.vpc_id

  ingress {
    description = "SSH from deployer IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip]
  }

  ingress {
    description     = "Service 1 (Flask) from ALB"
    from_port       = 5000
    to_port         = 5000
    protocol        = "tcp"
    security_groups = [aws_security_group.alb_sg.id]
  }

  ingress {
    description     = "Service 2 (Flask) from ALB"
    from_port       = 5001
    to_port         = 5001
    protocol        = "tcp"
    security_groups = [aws_security_group.alb_sg.id]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "ec2-sg" }
}

# =============================================================================
# IAM ROLE — Allows EC2 instances to pull images from ECR
# =============================================================================

resource "aws_iam_role" "ec2_ecr_role" {
  name = "EC2-ECR-ReadOnly"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = { Name = "EC2-ECR-ReadOnly" }
}

resource "aws_iam_role_policy_attachment" "ecr_read" {
  role       = aws_iam_role.ec2_ecr_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_instance_profile" "ec2_ecr_profile" {
  name = "EC2-ECR-ReadOnly-Profile"
  role = aws_iam_role.ec2_ecr_role.name
}

# =============================================================================
# APPLICATION LOAD BALANCER
# =============================================================================

resource "aws_lb" "alb" {
  name               = "devops-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_sg.id]
  subnets            = var.subnet_ids

  tags = { Name = "devops-alb" }
}

# Target Group for Service 1 (port 5000)
resource "aws_lb_target_group" "service1" {
  name     = "tg-service1"
  port     = 5000
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = { Name = "tg-service1" }
}

# Target Group for Service 2 (port 5001)
resource "aws_lb_target_group" "service2" {
  name     = "tg-service2"
  port     = 5001
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  tags = { Name = "tg-service2" }
}

# ALB Listener on port 80
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 80
  protocol          = "HTTP"

  # Default action: return 404 for unmatched paths
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "application/json"
      message_body = "{\"error\": \"Not Found\"}"
      status_code  = "404"
    }
  }
}

# Listener Rule: /service1* → Target Group Service 1
resource "aws_lb_listener_rule" "service1" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 1

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service1.arn
  }

  condition {
    path_pattern {
      values = ["/service1*"]
    }
  }
}

# Listener Rule: /service2* → Target Group Service 2
resource "aws_lb_listener_rule" "service2" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 2

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.service2.arn
  }

  condition {
    path_pattern {
      values = ["/service2*"]
    }
  }
}

# =============================================================================
# LAUNCH TEMPLATE
# =============================================================================

resource "aws_launch_template" "devops_lt" {
  name          = "devops-lt"
  image_id      = var.ami_id
  instance_type = var.instance_type
  key_name      = var.key_pair_name

  iam_instance_profile {
    arn = aws_iam_instance_profile.ec2_ecr_profile.arn
  }

  vpc_security_group_ids = [aws_security_group.ec2_sg.id]

  # User data: installs Docker, authenticates to ECR, deploys services
  user_data = base64encode(templatefile("${path.module}/user-data.sh", {
    aws_region     = var.aws_region
    aws_account_id = var.aws_account_id
  }))

  tag_specifications {
    resource_type = "instance"
    tags = { Name = "devops-asg-instance" }
  }

  tags = { Name = "devops-lt" }
}

# =============================================================================
# AUTO SCALING GROUP
# =============================================================================

resource "aws_autoscaling_group" "devops_asg" {
  name                = "devops-asg"
  desired_capacity    = 2
  min_size            = 2
  max_size            = 4
  vpc_zone_identifier = var.subnet_ids

  launch_template {
    id      = aws_launch_template.devops_lt.id
    version = "$Latest"
  }

  # Attach to both ALB target groups
  target_group_arns = [
    aws_lb_target_group.service1.arn,
    aws_lb_target_group.service2.arn,
  ]

  health_check_type         = "ELB"
  health_check_grace_period = 120

  tag {
    key                 = "Name"
    value               = "devops-asg-instance"
    propagate_at_launch = true
  }
}

# =============================================================================
# SCALE-OUT POLICY — CPU > 40% for 5 minutes
# =============================================================================

resource "aws_autoscaling_policy" "scale_out" {
  name                   = "scale-out-cpu-high"
  autoscaling_group_name = aws_autoscaling_group.devops_asg.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 40.0
  }
}
