# DevOps Assessment — Containerized Microservices Deployment to AWS

## Architecture

```
                              ┌──────────────┐
                              │   Internet   │
                              └──────┬───────┘
                                     │
                          ┌──────────▼──────────┐
                          │   Application Load   │
                          │   Balancer (ALB)      │
                          │   Port 80 (HTTP)      │
                          │                       │
                          │  devops-alb-1261225057│
                          │  .us-east-1.elb       │
                          │  .amazonaws.com       │
                          └──────────┬──────────┘
                                     │
                     ┌───────────────┼───────────────┐
                     │  Path-based Listener Rules    │
                     │                               │
              /service1*                      /service2*
                     │                               │
          ┌──────────▼──────────┐        ┌───────────▼──────────┐
          │  Target Group:      │        │  Target Group:       │
          │  tg-service1        │        │  tg-service2         │
          │  Port 5000          │        │  Port 5001           │
          └──────────┬──────────┘        └───────────┬──────────┘
                     │                               │
       ┌─────────────┴───────────────────────────────┴──────────┐
       │              VPC (us-east-1) — Default VPC              │
       │                                                         │
       │   ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐  │
       │     Auto Scaling Group (devops-asg)                    │
       │   │ min=2 | desired=2 | max=4                       │  │
       │   │ Scale-out: CPU > 40% for 5 min                  │  │
       │                                                        │
       │   │ ┌───────────────────┐  ┌───────────────────┐    │  │
       │     │  EC2 Instance 1   │  │  EC2 Instance 2   │      │
       │   │ │  t2.micro         │  │  t2.micro         │    │  │
       │     │  Ubuntu 24.04     │  │  Ubuntu 24.04     │      │
       │   │ │                   │  │                   │    │  │
       │     │ ┌───────────────┐ │  │ ┌───────────────┐ │      │
       │   │ │ │ service1      │ │  │ │ service1      │ │    │  │
       │     │ │ Flask :5000   │ │  │ │ Flask :5000   │ │      │
       │   │ │ └───────────────┘ │  │ └───────────────┘ │    │  │
       │     │ ┌───────────────┐ │  │ ┌───────────────┐ │      │
       │   │ │ │ service2      │ │  │ │ service2      │ │    │  │
       │     │ │ Flask :5001   │ │  │ │ Flask :5001   │ │      │
       │   │ │ └───────────────┘ │  │ └───────────────┘ │    │  │
       │     └───────────────────┘  └───────────────────┘      │
       │   └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘  │
       │                                                         │
       │   ┌─────────────────────────────────────────────┐      │
       │   │  Amazon ECR                                  │      │
       │   │  ├── service1:latest                         │      │
       │   │  └── service2:latest                         │      │
       │   └─────────────────────────────────────────────┘      │
       └─────────────────────────────────────────────────────────┘
```

## AWS Region

**Region:** `us-east-1` (N. Virginia)

## Services

| Service | Internal Port | Health Check | Routes |
|---------|--------------|--------------|--------|
| service1 | 5000 | `GET /health` → `{"status": "healthy"}` | `/`, `/service1` |
| service2 | 5001 | `GET /health` → `{"status": "healthy"}` | `/`, `/service2` |

Both services are Python Flask applications with Prometheus metrics exporter (`prometheus-flask-exporter`).

## AWS Components

| Component | Details |
|-----------|---------|
| **ECR** | `248189901654.dkr.ecr.us-east-1.amazonaws.com/service1`, `service2` |
| **EC2** | 2× `t2.micro`, Ubuntu 24.04 LTS, managed by ASG |
| **IAM Role** | `EC2-ECR-ReadOnly` with `AmazonEC2ContainerRegistryReadOnly` |
| **ALB** | `devops-alb-1261225057.us-east-1.elb.amazonaws.com` |
| **Target Groups** | `tg-service1` (port 5000), `tg-service2` (port 5001) |
| **Security Groups** | `alb-sg` (80/443 public), `ec2-sg` (5000/5001 from ALB only, 22 from deployer IP) |
| **Launch Template** | `devops-lt` — user-data installs Docker, authenticates ECR, deploys services |
| **ASG** | `devops-asg`: min=2, desired=2, max=4, CPU > 40% scale-out policy |

---

## Deployment Steps

### Prerequisites

- AWS account with CLI configured (`aws configure`)
- Docker installed locally
- Git

### Stage A: Push Docker Images to ECR

```bash
# Set variables
export AWS_REGION=us-east-1
export AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

# Create ECR repositories
aws ecr create-repository --repository-name service1 --region $AWS_REGION
aws ecr create-repository --repository-name service2 --region $AWS_REGION

# Authenticate Docker to ECR
aws ecr get-login-password --region $AWS_REGION | \
  docker login --username AWS --password-stdin $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com

# Build images (--platform for macOS Apple Silicon compatibility with EC2)
docker buildx build --platform linux/amd64 --provenance=false -t service1:latest ./service1
docker buildx build --platform linux/amd64 --provenance=false -t service2:latest ./service2

# Tag and push
docker tag service1:latest $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/service1:latest
docker tag service2:latest $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/service2:latest
docker push $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/service1:latest
docker push $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/service2:latest

# Verify
aws ecr describe-repositories --repository-names service1 service2 --region $AWS_REGION
```

### Stage B: Launch EC2 Instances

1. **Create IAM Role** (`EC2-ECR-ReadOnly`): Trusted entity = EC2, attach `AmazonEC2ContainerRegistryReadOnly`
2. **Create Security Groups**:
   - `alb-sg`: Inbound HTTP 80, HTTPS 443 from `0.0.0.0/0`
   - `ec2-sg`: Inbound SSH 22 from deployer IP/32, TCP 5000 + 5001 from `alb-sg` only
3. **Launch 2× EC2 instances**: Ubuntu 24.04 LTS, t2.micro, same VPC/AZ, public IP enabled, IAM role attached
4. **User data** installs Docker, AWS CLI, and starts the Docker daemon

```bash
#!/bin/bash
set -ex
apt-get update -y
apt-get install -y docker.io docker-compose-v2 curl unzip
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "/tmp/awscliv2.zip"
cd /tmp && unzip -o awscliv2.zip && ./aws/install
systemctl enable docker && systemctl start docker
usermod -aG docker ubuntu
```

### Stage C: Deploy Services via Docker Compose

On each EC2 instance:

```bash
# Authenticate to ECR
export AWS_REGION=us-east-1
export AWS_ACCOUNT_ID=248189901654
aws ecr get-login-password --region $AWS_REGION | \
  docker login --username AWS --password-stdin $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com

# Deploy (docker-compose.yml pulls from ECR)
docker compose up -d

# Verify
curl http://localhost:5000/health   # → {"status":"healthy"}
curl http://localhost:5001/health   # → {"status":"healthy"}
```

### Stage D: Configure ALB with Path-Based Routing

1. **Create Target Group `tg-service1`**: HTTP, port 5000, health check `/health`
2. **Create Target Group `tg-service2`**: HTTP, port 5001, health check `/health`
3. **Register EC2 instances** in both target groups
4. **Create ALB** (`devops-alb`): Internet-facing, attach `alb-sg`, select ≥2 AZs
5. **HTTP:80 listener rules**:
   - Path `/service1*` → Forward to `tg-service1`
   - Path `/service2*` → Forward to `tg-service2`
   - Default → Fixed 404 response

### Stage E: Run Verification Script

```bash
export AWS_REGION=us-east-1
chmod +x verify_endpoints.sh
./verify_endpoints.sh devops-alb-1261225057.us-east-1.elb.amazonaws.com
```

Output:
```
  Results: 7 passed / 0 failed / 7 total
  ✓ SUCCESS: All checks passed!
```

---

## Bonus: Auto Scaling Group

### Implementation

1. **Launch Template** (`devops-lt`): User-data script installs Docker, authenticates to ECR, creates `docker-compose.yml`, and runs `docker compose up -d`
2. **ASG** (`devops-asg`): min=2, desired=2, max=4, attached to both `tg-service1` and `tg-service2`
3. **Scaling Policy** (`cpu-scale-out`): Target tracking — ASGAverageCPUUtilization > 40%

### Scale-Out Evidence

Stress test was performed using `stress --cpu 4 --timeout 600` on ASG instances. CloudWatch alarm `TargetTracking-devops-asg-AlarmHigh` triggered, causing the ASG to scale from 2 → 3 instances. See `screenshots/asg-scale-out-activity.png` for the Activity History showing the event.

### Terraform (IaC)

All bonus infrastructure is also codified in the `terraform/` directory. The Terraform code provisions:
- Security Groups (ALB + EC2)
- IAM Role and Instance Profile
- ALB with Target Groups and path-based listener rules
- Launch Template with user-data
- Auto Scaling Group with target tracking scaling policy

```bash
cd terraform/
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your values
terraform init
terraform plan
terraform apply
```

---

## Cleanup Confirmation

All AWS resources have been torn down after the assessment:

- [x] Auto Scaling Group (`devops-asg`) deleted
- [x] Launch Template (`devops-lt`) deleted
- [x] Scaling Policy and CloudWatch alarms deleted
- [x] ALB (`devops-alb`) deleted
- [x] Target Groups (`tg-service1`, `tg-service2`) deleted
- [x] EC2 Instances terminated
- [x] ECR repositories deleted (`--force`)
- [x] Security Groups (`ec2-sg`, `alb-sg`) removed
- [x] IAM Role (`EC2-ECR-ReadOnly`) and Instance Profile deleted
- [x] Key Pair (`devops-key`) deleted

---

## Repository Structure

```
.
├── README.md                  # This file — architecture, deployment steps, verification
├── docker-compose.yml         # EC2 deployment compose file (pulls from ECR)
├── verify_endpoints.sh        # Health check verification script
├── service1/
│   ├── Dockerfile
│   ├── service1.py
│   └── requirements.txt
├── service2/
│   ├── Dockerfile
│   ├── service2.py
│   └── requirements.txt
├── terraform/                 # Bonus — Infrastructure as Code
│   ├── main.tf
│   ├── variables.tf
│   ├── outputs.tf
│   ├── user-data.sh
│   └── terraform.tfvars.example
└── screenshots/               # Deployment evidence
    ├── ecr-repositories.png
    ├── docker-ps-instance1.png
    ├── docker-ps-instance2.png
    ├── alb-curl-responses.png
    ├── verify-script-output.png
    └── asg-scale-out-activity.png
```
