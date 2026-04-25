# Complete AWS ECS Deployment Workflow Guide

This guide provides step-by-step instructions for deploying the ECS Commerce Demo application to AWS.

---

## **PHASE 0: Prerequisites & Account Setup**

### Step 0.1: Verify AWS Account & CLI Configuration

```powershell
# Check your AWS identity
aws sts get-caller-identity

# Configure AWS CLI with your credentials
aws configure
# Enter:
# AWS Access Key ID: [Your Access Key]
# AWS Secret Access Key: [Your Secret Key]
# Default region: us-east-1
# Default output format: json
```

### Step 0.2: Set Environment Variables

```powershell
# Set CLI Variables for Reusability
$Region = "us-east-1"
$ProjectName = "ecs-commerce-demo"
$Tag = "v1"
$Bucket_Name = "ecs-commerce-demo-terraform-state-bucket"
$AccountId = (aws sts get-caller-identity --query Account --output text)
```

### Step 0.3: Prerequisites to Install

- **AWS CLI v2** - [Install](https://aws.amazon.com/cli/)
- **Terraform** v1.0+ - [Install](https://www.terraform.io/downloads)
- **Docker Desktop** - [Install](https://www.docker.com/products/docker-desktop)
- **Git** - For version control
- **PowerShell 5.1+** or similar terminal

### Step 0.4: AWS Permissions Required

Ensure your AWS IAM user/role has these permissions:
- EC2 (VPC, Security Groups, Load Balancers)
- ECS (Clusters, Services, Task Definitions)
- ECR (Repository creation and management)
- RDS (PostgreSQL database)
- ElastiCache (Redis)
- IAM (Roles and policies)
- S3 (Terraform state and bucket operations)
- CloudWatch (Logging)
- API Gateway
- CloudFormation

---

## **PHASE 1: Set Up Terraform State Management**

### Step 1.1: Create S3 Bucket for Terraform State

```powershell
# Create S3 bucket for storing Terraform state
aws s3api create-bucket `
  --bucket $Bucket_Name `
  --region $Region

# Enable versioning for state file protection
aws s3api put-bucket-versioning `
  --bucket $Bucket_Name `
  --versioning-configuration Status=Enabled

# Enable server-side encryption
aws s3api put-bucket-encryption `
  --bucket $Bucket_Name `
  --server-side-encryption-configuration '{
    "Rules": [{
      "ApplyServerSideEncryptionByDefault": {
        "SSEAlgorithm": "AES256"
      }
    }]
  }'

# Block public access to the bucket
aws s3api put-public-access-block `
  --bucket $Bucket_Name `
  --public-access-block-configuration `
  "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"
```

### Step 1.2: Create Backend Configuration File

Create file: `infra/terraform/backend.hcl`

```hcl
bucket         = "ecs-commerce-demo-terraform-state-bucket"
key            = "terraform.tfstate"
region         = "us-east-1"
encrypt        = true
dynamodb_table = "terraform-locks"
```

### Step 1.3: Create DynamoDB Table for State Locking (Optional but Recommended)

```powershell
aws dynamodb create-table `
  --table-name terraform-locks `
  --attribute-definitions AttributeName=LockID,AttributeType=S `
  --key-schema AttributeName=LockID,KeyType=HASH `
  --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5 `
  --region $Region
```

---

## **PHASE 2: Configure Terraform Variables**

### Step 2.1: Review and Update terraform.tfvars

File: `infra/terraform/terraform.tfvars`

```hcl
aws_region              = "us-east-1"
project_name            = "ecs-commerce-demo"
db_password             = "ChangeMe123!"  # ⚠️ CHANGE THIS - Use strong password
image_tag               = "v1"
deploy_ecs_services     = false           # Keep false for now
cloud_map_namespace     = "commerce.local"
api_gateway_stage       = "prod"
vpc_cidr                = "10.40.0.0/16"
public_subnet_cidrs     = ["10.40.1.0/24", "10.40.2.0/24"]
private_subnet_cidrs    = ["10.40.11.0/24", "10.40.12.0/24"]
```

**⚠️ Important Security Notes:**
- Store `db_password` in AWS Secrets Manager or use Terraform variables
- Never commit sensitive data to version control
- Use environment-specific values for each deployment

### Step 2.2: Customize Variables (Optional)

Edit `infra/terraform/variables.tf` to adjust:
- VPC CIDR blocks
- Database name/username
- Availability zones
- Instance sizes
- Auto-scaling parameters

---

## **PHASE 3: Deploy Base Infrastructure (Without ECS Services)**

### Step 3.1: Initialize Terraform

```powershell
cd .\infra\terraform

# Initialize Terraform with backend configuration
terraform init -backend-config="backend.hcl"
```

### Step 3.2: Plan Infrastructure Deployment

```powershell
# Create and review the execution plan
terraform plan -out=tfplan

# Review the output carefully to ensure:
# ✓ VPC and subnets are created correctly
# ✓ Security groups are configured
# ✓ Database and cache resources are planned
# ✓ IAM roles are set up
```

### Step 3.3: Apply Infrastructure

```powershell
# Deploy AWS resources
terraform apply tfplan

# This creates:
# - VPC with public and private subnets
# - NAT Gateway for private subnet egress
# - Security groups and NACLs
# - RDS PostgreSQL database
# - ElastiCache Redis cluster
# - ECS Cluster (without services)
# - API Gateway
# - CloudWatch Log Groups
# - IAM roles and policies
```

### Step 3.4: Verify Infrastructure

```powershell
# Get Terraform outputs
terraform output

# Expected outputs:
# - cluster_name
# - database_endpoint
# - redis_endpoint
# - api_gateway_url
# - load_balancer_dns

# Verify AWS resources
aws ec2 describe-vpcs --filter "Name=tag:Name,Values=ecs-commerce-demo*"
aws rds describe-db-instances
aws elasticache describe-cache-clusters
```

---

## **PHASE 4: Build & Push Docker Images to ECR**

### Step 4.1: Authenticate Docker with AWS ECR

```powershell
cd ..\..  # Return to project root

$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"

# Login to ECR (valid for 12 hours)
aws ecr get-login-password --region $Region | `
  docker login --username AWS --password-stdin $Registry

# Verify login success
docker ps  # Should show no errors
```

### Step 4.2: Build, Tag, and Push Frontend Image

```powershell
# Build frontend
docker build -t "$ProjectName-frontend:$Tag" .\apps\frontend

# Tag for ECR
docker tag "$ProjectName-frontend:$Tag" "$Registry/$ProjectName-frontend:$Tag"

# Push to ECR
docker push "$Registry/$ProjectName-frontend:$Tag"

# Verify
aws ecr describe-images --repository-name $ProjectName-frontend
```

### Step 4.3: Build, Tag, and Push Service Images

```powershell
# Array of services to build
$services = @("gateway", "catalog", "cart", "order", "payment", "notification")

foreach ($service in $services) {
    Write-Host "Building and pushing $service..." -ForegroundColor Green
    
    # Build image
    docker build -t "$ProjectName-$service`:$Tag" .\services\$service
    
    # Tag for ECR
    docker tag "$ProjectName-$service`:$Tag" "$Registry/$ProjectName-$service`:$Tag"
    
    # Push to ECR
    docker push "$Registry/$ProjectName-$service`:$Tag"
    
    # Verify
    aws ecr describe-images --repository-name "$ProjectName-$service"
}

Write-Host "All services pushed successfully!" -ForegroundColor Green
```

### Step 4.4: Verify All Images in ECR

```powershell
# List all repositories
aws ecr describe-repositories --query 'repositories[*].repositoryName'

# Verify images exist with correct tags
aws ecr list-images --repository-name "$ProjectName-frontend" --filter "tagStatus=TAGGED"
```

---

## **PHASE 5: Deploy ECS Services**

### Step 5.1: Update Terraform Configuration to Deploy ECS

Edit `infra/terraform/terraform.tfvars`:

```hcl
deploy_ecs_services = true  # Change from false to true
image_tag            = "v1"  # Must match images pushed to ECR
```

### Step 5.2: Plan ECS Deployment

```powershell
cd .\infra\terraform

# Create execution plan for ECS services
terraform plan -out=tfplan2

# Review to ensure:
# ✓ Task definitions are created for all services
# ✓ ECS services are registered
# ✓ Load balancer rules are configured
# ✓ Auto-scaling policies are applied
```

### Step 5.3: Deploy ECS Services

```powershell
# Deploy ECS services
terraform apply tfplan2

# This creates:
# - Task definitions for each microservice
# - ECS Services with desired task count
# - CloudWatch Log Groups for each service
# - Load Balancer target groups and listeners
# - Auto-scaling policies
```

### Step 5.4: Monitor Service Deployment

```powershell
# Get ECS cluster details
$ClusterName = (terraform output -raw cluster_name)

# List running tasks
aws ecs list-tasks --cluster $ClusterName --launch-type FARGATE

# Describe task details
aws ecs list-tasks --cluster $ClusterName --launch-type FARGATE | `
  jq -r '.taskArns[]' | `
  xargs -I {} aws ecs describe-tasks --cluster $ClusterName --tasks {}

# Watch service events
aws ecs describe-services --cluster $ClusterName --services catalog-service
```

### Step 5.5: Verify All Services Are Running

```powershell
# Get all services in the cluster
aws ecs list-services --cluster $ClusterName --launch-type FARGATE

# Check service status (should show RUNNING)
foreach ($service in @("gateway", "catalog", "cart", "order", "payment", "notification")) {
    aws ecs describe-services `
      --cluster $ClusterName `
      --services "$service-service" `
      --query 'services[0].{Status:status, TaskCount:runningCount}'
}

# View CloudWatch logs
aws logs tail "/ecs/$ProjectName-gateway" --follow
```

### Step 5.6: Verify Networking

```powershell
# Get Load Balancer URL
$ALB_DNS = (terraform output -raw load_balancer_dns)

# Test connectivity
Invoke-WebRequest -Uri "http://$ALB_DNS" -UseBasicParsing

# Check API Gateway URL
$API_URL = (terraform output -raw api_gateway_url)
Invoke-WebRequest -Uri $API_URL -UseBasicParsing
```

---

## **PHASE 6: Set Up CI/CD Pipeline with GitHub Actions**

### Step 6.1: Create GitHub OIDC Provider

```powershell
# This enables GitHub Actions to authenticate with AWS without storing secrets

# Get GitHub's OIDC certificate thumbprint
$thumbprint = (
  [System.Net.ServicePointManager]::ServerCertificateValidationCallback = {$true}
  $conn = New-Object System.Net.WebClient
  $cert = [System.Net.ServicePointManager]::FindServicePoint("https://token.actions.githubusercontent.com").Certificate
  $certBytes = $cert.GetRawCertData()
  $sha1 = New-Object System.Security.Cryptography.SHA1CryptoServiceProvider
  $hash = $sha1.ComputeHash($certBytes)
  [System.BitConverter]::ToString($hash) -replace "-"
).ToLower()

# Create OIDC provider
aws iam create-open-id-connect-provider `
  --url "https://token.actions.githubusercontent.com" `
  --client-id-list "sts.amazonaws.com" `
  --thumbprint-list $thumbprint

# Verify provider created
aws iam list-open-id-connect-providers
```

### Step 6.2: Create GitHub Actions IAM Role

File: `infra/github-actions/github-actions-deploy-policy.json`

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ecr:GetAuthorizationToken",
        "ecr:BatchGetImage",
        "ecr:GetDownloadUrlForLayer",
        "ecr:PutImage",
        "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload"
      ],
      "Resource": "arn:aws:ecr:us-east-1:*:repository/ecs-commerce-demo-*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecs:UpdateService",
        "ecs:DescribeServices",
        "ecs:DescribeTaskDefinition",
        "ecs:DescribeCluster"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "s3:GetObject",
        "s3:PutObject"
      ],
      "Resource": "arn:aws:s3:::ecs-commerce-demo-terraform-state-bucket/*"
    }
  ]
}
```

Create the role:

```powershell
# Create role
aws iam create-role `
  --role-name github-actions-ecs-deploy-role `
  --assume-role-policy-document file://infra/github-actions/github-oidc-trust-policy.json

# Attach policy
aws iam put-role-policy `
  --role-name github-actions-ecs-deploy-role `
  --policy-name github-actions-deploy-policy `
  --policy-document file://infra/github-actions/github-actions-deploy-policy.json

# Get role ARN
aws iam get-role --role-name github-actions-ecs-deploy-role --query 'Role.Arn'
```

### Step 6.3: Create GitHub Actions Workflow

Create: `.github/workflows/deploy-ecs.yml`

```yaml
name: Deploy to ECS

on:
  push:
    branches:
      - main
  workflow_dispatch:

env:
  AWS_REGION: us-east-1
  PROJECT_NAME: ecs-commerce-demo
  IMAGE_TAG: v1

jobs:
  build-and-deploy:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write

    steps:
      - name: Checkout code
        uses: actions/checkout@v3

      - name: Configure AWS credentials
        uses: aws-actions/configure-aws-credentials@v2
        with:
          role-to-assume: arn:aws:iam::${{ secrets.AWS_ACCOUNT_ID }}:role/github-actions-ecs-deploy-role
          aws-region: ${{ env.AWS_REGION }}

      - name: Login to ECR
        run: |
          aws ecr get-login-password --region ${{ env.AWS_REGION }} | \
            docker login --username AWS --password-stdin ${{ secrets.AWS_ACCOUNT_ID }}.dkr.ecr.${{ env.AWS_REGION }}.amazonaws.com

      - name: Build and push Docker images
        run: |
          REGISTRY="${{ secrets.AWS_ACCOUNT_ID }}.dkr.ecr.${{ env.AWS_REGION }}.amazonaws.com"
          
          # Build and push each service
          for service in frontend gateway catalog cart order payment notification; do
            CONTEXT="./apps/$service"
            if [ "$service" = "frontend" ]; then
              CONTEXT="./apps/frontend"
            else
              CONTEXT="./services/$service"
            fi
            
            docker build -t "$REGISTRY/${{ env.PROJECT_NAME }}-$service:${{ env.IMAGE_TAG }}" $CONTEXT
            docker push "$REGISTRY/${{ env.PROJECT_NAME }}-$service:${{ env.IMAGE_TAG }}"
          done

      - name: Deploy to ECS
        run: |
          # Update ECS services to use new images
          CLUSTER_NAME="${{ env.PROJECT_NAME }}-cluster"
          
          for service in gateway catalog cart order payment notification; do
            aws ecs update-service \
              --cluster "$CLUSTER_NAME" \
              --service "$service-service" \
              --force-new-deployment

            echo "Deployed $service"
          done
```

### Step 6.4: Add GitHub Secrets

Add these secrets to your GitHub repository (Settings → Secrets and variables):

```
AWS_ACCOUNT_ID: <your-aws-account-id>
AWS_REGION: us-east-1
```

---

## **PHASE 7: Verify Deployment**

### Step 7.1: Test Application Endpoints

```powershell
# Get the load balancer DNS
$ALB_DNS = (
  cd .\infra\terraform
  terraform output -raw load_balancer_dns
)

# Test Frontend
$frontendUrl = "http://$ALB_DNS"
Invoke-WebRequest -Uri $frontendUrl -UseBasicParsing

# Test API Gateway
$apiUrl = (terraform output -raw api_gateway_url)
Invoke-WebRequest -Uri "$apiUrl/health" -UseBasicParsing
```

### Step 7.2: Check Service Logs

```powershell
# View logs for each service
$services = @("gateway", "catalog", "cart", "order", "payment", "notification")

foreach ($service in $services) {
    Write-Host "Logs for $service:" -ForegroundColor Green
    aws logs tail "/ecs/$ProjectName-$service" --since 1h
}
```

### Step 7.3: Verify Database Connectivity

```powershell
# Get RDS endpoint
$DbEndpoint = (terraform output -raw db_endpoint)

# Test connectivity (requires psql installed)
psql -h $DbEndpoint -U postgres -d commerce -c "SELECT version();"
```

### Step 7.4: Monitor with CloudWatch

```powershell
# View ECS cluster dashboard
aws ecs describe-clusters --clusters "$ProjectName-cluster"

# Get CPU/Memory metrics
aws cloudwatch get-metric-statistics `
  --namespace AWS/ECS `
  --metric-name CPUUtilization `
  --dimensions Name=ServiceName,Value=gateway-service `
  --start-time (Get-Date).AddHours(-1) `
  --end-time (Get-Date) `
  --period 300 `
  --statistics Average
```

---

## **PHASE 8: Post-Deployment Configuration**

### Step 8.1: Set Up Database

```powershell
# Connect to RDS database
$DbEndpoint = (terraform output -raw db_endpoint)

# Run migrations if needed
# Example: Your app should handle database initialization

# Verify database was created
psql -h $DbEndpoint -U postgres -l
```

### Step 8.2: Configure Auto-Scaling

```powershell
# Review auto-scaling policies
aws application-autoscaling describe-scaling-policies `
  --service-namespace ecs `
  --resource-id service/$ProjectName-cluster/gateway-service
```

### Step 8.3: Set Up CloudWatch Alarms

```powershell
# Example: Create alarm for high CPU
aws cloudwatch put-metric-alarm `
  --alarm-name $ProjectName-high-cpu `
  --alarm-description "Alert when CPU exceeds 70%" `
  --metric-name CPUUtilization `
  --namespace AWS/ECS `
  --statistic Average `
  --period 300 `
  --evaluation-periods 2 `
  --threshold 70 `
  --comparison-operator GreaterThanThreshold
```

---

## **PHASE 9: Monitoring & Maintenance**

### Step 9.1: Set Up CloudWatch Dashboard

```powershell
# Create custom CloudWatch dashboard
aws cloudwatch put-dashboard `
  --dashboard-name "$ProjectName-dashboard" `
  --dashboard-body file://monitoring-dashboard.json
```

### Step 9.2: Configure Logging

```powershell
# View all log groups
aws logs describe-log-groups --query 'logGroups[*].logGroupName'

# Stream logs in real-time
aws logs tail "/ecs/$ProjectName-gateway" --follow
```

### Step 9.3: Set Up Notifications

```powershell
# Create SNS topic for alerts
aws sns create-topic --name $ProjectName-alerts

# Subscribe to alerts
aws sns subscribe `
  --topic-arn "arn:aws:sns:$Region:$AccountId:$ProjectName-alerts" `
  --protocol email `
  --notification-endpoint "your-email@example.com"
```

---

## **PHASE 10: Cleanup & Destruction**

### Step 10.1: Destroy Infrastructure (When Needed)

```powershell
cd .\infra\terraform

# Plan destruction
terraform plan -destroy

# Destroy all resources
terraform destroy

# Verify resources are deleted
aws ec2 describe-vpcs --filter "Name=tag:Name,Values=$ProjectName*"
```

### Step 10.2: Clean Up ECR Repositories

```powershell
# List all repositories
aws ecr describe-repositories --query 'repositories[*].repositoryName'

# Delete a repository and its images
aws ecr delete-repository `
  --repository-name $ProjectName-frontend `
  --force

# Delete S3 state bucket (make sure it's empty first)
aws s3 rb s3://$Bucket_Name --force
```

---

## **Troubleshooting Guide**

### Issue: ECS Tasks Failing to Start

```powershell
# Check task status
aws ecs describe-tasks --cluster $ClusterName --tasks <task-arn>

# View task logs in CloudWatch
aws logs tail "/ecs/$ProjectName-<service>" --follow

# Common causes:
# 1. Docker image not found in ECR - verify image exists and tag is correct
# 2. Memory/CPU allocation too low - increase in task definition
# 3. Security group blocking traffic - verify security group rules
```

### Issue: Cannot Connect to RDS Database

```powershell
# Verify security group allows traffic
aws ec2 describe-security-groups --group-ids <sg-id>

# Test connectivity from a bastion host
# Or temporarily allow all traffic for testing (security risk!)
```

### Issue: API Gateway Not Responding

```powershell
# Check API Gateway status
aws apigateway get-stage --rest-api-id <api-id> --stage-name prod

# View API logs
aws logs tail "/aws/apigateway/$ProjectName" --follow
```

### Issue: High Cost on AWS Bill

```powershell
# Review running services
aws ecs list-services --cluster $ClusterName

# Check RDS instance size
aws rds describe-db-instances --query 'DBInstances[*].[DBInstanceIdentifier,DBInstanceClass]'

# Monitor CloudWatch metrics for unused resources
```

---

## **Security Best Practices**

1. **Secrets Management**
   - Store database passwords in AWS Secrets Manager
   - Use IAM roles instead of access keys
   - Rotate credentials regularly

2. **Network Security**
   - Use VPC with public/private subnets
   - Enable WAF on API Gateway
   - Use NACLs and security groups

3. **Container Security**
   - Scan Docker images for vulnerabilities
   - Use minimal base images
   - Keep dependencies updated

4. **Access Control**
   - Use IAM roles and policies
   - Enable MFA for console access
   - Audit CloudTrail logs

5. **Encryption**
   - Enable S3 bucket encryption
   - Use TLS for data in transit
   - Encrypt RDS database

---

## **Useful Commands Reference**

```powershell
# Get cluster information
aws ecs describe-clusters --clusters $ProjectName-cluster

# List all tasks in cluster
aws ecs list-tasks --cluster $ProjectName-cluster

# View service details
aws ecs describe-services --cluster $ProjectName-cluster --services gateway-service

# Scale service manually
aws ecs update-service --cluster $ProjectName-cluster --service gateway-service --desired-count 3

# Force update service (redeploy)
aws ecs update-service --cluster $ProjectName-cluster --service gateway-service --force-new-deployment

# View Terraform state
cd infra/terraform
terraform state list
terraform state show aws_ecs_service.gateway

# Get Terraform outputs
terraform output

# Validate Terraform
terraform validate

# Format Terraform files
terraform fmt -recursive
```

---

## **Summary Checklist**

- [ ] AWS CLI configured
- [ ] S3 state bucket created
- [ ] Terraform initialized
- [ ] Infrastructure deployed (deploy_ecs_services = false)
- [ ] Docker images built and pushed to ECR
- [ ] ECS services deployed (deploy_ecs_services = true)
- [ ] Services verified as running
- [ ] Endpoints tested and working
- [ ] GitHub Actions CI/CD configured
- [ ] CloudWatch monitoring set up
- [ ] Backups configured (RDS, ElastiCache)
- [ ] Security groups reviewed
- [ ] DNS configured if using custom domain

---

## **Next Steps**

1. Customize the application for your needs
2. Set up domain name (Route 53)
3. Configure SSL/TLS certificates (ACM)
4. Implement additional monitoring
5. Set up backup and disaster recovery procedures
6. Plan capacity and auto-scaling parameters
7. Document team runbooks and procedures

