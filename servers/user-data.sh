#!/bin/bash
set -ex

apt-get update -y
apt-get install -y docker.io docker-compose-v2 curl unzip

curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "/tmp/awscliv2.zip"
cd /tmp && unzip -o awscliv2.zip && ./aws/install

systemctl enable docker
systemctl start docker
usermod -aG docker ubuntu

sleep 5

AWS_REGION="${aws_region}"
AWS_ACCOUNT_ID="${aws_account_id}"
aws ecr get-login-password --region $AWS_REGION | \
  docker login --username AWS --password-stdin $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com

mkdir -p /home/ubuntu/app
cd /home/ubuntu/app

cat << 'EOF' > docker-compose.yml
version: "3.8"
services:
  service1:
    image: ${aws_account_id}.dkr.ecr.${aws_region}.amazonaws.com/service1:latest
    container_name: service1
    ports:
      - "5000:5000"
    environment:
      - FLASK_ENV=production
    restart: unless-stopped
  service2:
    image: ${aws_account_id}.dkr.ecr.${aws_region}.amazonaws.com/service2:latest
    container_name: service2
    ports:
      - "5001:5001"
    environment:
      - FLASK_ENV=production
    restart: unless-stopped
EOF

chown -R ubuntu:ubuntu /home/ubuntu/app

docker compose up -d

echo "$(date): User data script completed successfully" >> /var/log/user-data.log
