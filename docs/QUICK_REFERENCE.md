# AWS Deployment Quick Reference Checklist

## Quick Deploy Command Sequence

```powershell
# =============================================
# PHASE 0: Setup & Prerequisites
# =============================================

# 1. Verify AWS credentials
aws sts get-caller-identity

# 2. Set variables
$Region = "us-east-1"
$ProjectName = "ecs-commerce-demo"
$Tag = "v1"
$Bucket_Name = "ecs-commerce-demo-terraform-state-bucket"
$AccountId = (aws sts get-caller-identity --query Account --output text)
$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"


# =============================================
# PHASE 1: Create Terraform State Backend
# =============================================

# 3. Create S3 bucket for state
aws s3api create-bucket --bucket $Bucket_Name --region $Region
aws s3api put-bucket-versioning --bucket $Bucket_Name --versioning-configuration Status=Enabled


# =============================================
# PHASE 2: Deploy Base Infrastructure
# =============================================

# 4. Initialize Terraform (ONE TIME)
cd .\infra\terraform
terraform init -backend-config="backend.hcl"

# 5. Plan infrastructure (review output)
terraform plan -out=tfplan

# 6. Deploy infrastructure (takes ~20-30 minutes)
terraform apply tfplan

# Keep deploy_ecs_services = false at this stage


# =============================================
# PHASE 3: Build & Push Docker Images
# =============================================

# 7. Return to project root
cd ..\..

# 8. Login to ECR
aws ecr get-login-password --region $Region | docker login --username AWS --password-stdin $Registry

# 9. Build and push all images
$services = @("frontend", "gateway", "catalog", "cart", "order", "payment", "notification")

foreach ($service in $services) {
    $imagePath = if ($service -eq "frontend") { ".\apps\frontend" } else { ".\services\$service" }
    
    docker build -t "$ProjectName-$service`:$Tag" $imagePath
    docker tag "$ProjectName-$service`:$Tag" "$Registry/$ProjectName-$service`:$Tag"
    docker push "$Registry/$ProjectName-$service`:$Tag"
    
    Write-Host "✓ Pushed $service" -ForegroundColor Green
}


# =============================================
# PHASE 4: Deploy ECS Services
# =============================================

# 10. Update terraform.tfvars
# Change: deploy_ecs_services = true

# 11. Plan ECS deployment
cd .\infra\terraform
terraform plan -out=tfplan2

# 12. Deploy ECS services (takes ~10-15 minutes)
terraform apply tfplan2

# 13. Get outputs
terraform output


# =============================================
# PHASE 5: Verify Deployment
# =============================================

# 14. Check services are running
$ClusterName = (terraform output -raw cluster_name)
aws ecs list-tasks --cluster $ClusterName --launch-type FARGATE

# 15. Get load balancer DNS
$ALB_DNS = (terraform output -raw load_balancer_dns)

# 16. Test application
Invoke-WebRequest -Uri "http://$ALB_DNS" -UseBasicParsing

# 17. View logs
aws logs tail "/ecs/$ProjectName-gateway" --follow

```

---

## Phase Timeline Estimates

| Phase | Task | Duration |
|-------|------|----------|
| 0 | Prerequisites Setup | 15 min |
| 1 | S3 State Setup | 5 min |
| 2 | Infrastructure Deploy | 25-35 min |
| 3 | Build & Push Images | 20-30 min |
| 4 | ECS Services Deploy | 10-20 min |
| 5 | Verification | 10 min |
| **Total** | **First Time Deployment** | **90-130 min** |

---

## Key Configuration Files

| File | Purpose | Notes |
|------|---------|-------|
| `terraform.tfvars` | Terraform variables | Update `deploy_ecs_services` flag |
| `backend.hcl` | S3 backend config | Create manually |
| `docker-compose.yml` | Local dev environment | Reference only for prod |
| `infra/terraform/*.tf` | Infrastructure definitions | Don't edit directly |

---

## Important Flags & Settings

### terraform.tfvars Settings

```hcl
# PHASE 2: Keep this FALSE
deploy_ecs_services = false

# PHASE 4: Change to TRUE
deploy_ecs_services = true

# Always set strong password
db_password = "YourStrongPassword123!"

# Image tag must match pushed images
image_tag = "v1"
```

---

## Verification Commands

```powershell
# Check infrastructure exists
aws ec2 describe-vpcs --filter "Name=tag:Name,Values=ecs-commerce-demo*"

# Check ECR images
aws ecr list-images --repository-name "ecs-commerce-demo-gateway"

# Check ECS cluster
aws ecs list-services --cluster ecs-commerce-demo-cluster

# Check RDS database
aws rds describe-db-instances --query 'DBInstances[*].[DBInstanceIdentifier,DBInstanceStatus]'

# Check ElastiCache
aws elasticache describe-cache-clusters --query 'CacheClusters[*].[CacheClusterId,CacheClusterStatus]'

# Get all service logs
aws logs describe-log-groups --query 'logGroups[*].logGroupName'

# Stream logs in real-time
aws logs tail "/ecs/ecs-commerce-demo-gateway" --follow
```

---

## Troubleshooting Quick Links

| Problem | Solution |
|---------|----------|
| ECS tasks won't start | Check CloudWatch logs, verify image exists in ECR |
| Can't login to ECR | Run `aws ecr get-login-password` command again |
| Terraform fails | Check AWS credentials, verify S3 bucket exists |
| Database connection fails | Verify security group allows port 5432 |
| API not responding | Check API Gateway in AWS console, verify ALB health |

---

## Cleanup (Destroy Resources)

```powershell
# Only run when you want to DELETE everything

cd .\infra\terraform

# Plan deletion (review first!)
terraform plan -destroy

# Actually destroy resources
terraform destroy

# Delete ECR repositories
aws ecr delete-repository --repository-name ecs-commerce-demo-frontend --force

# Delete S3 state bucket
aws s3 rb s3://ecs-commerce-demo-terraform-state-bucket --force
```

---

## Cost Monitoring

```powershell
# Estimate monthly costs
# Frontend ECS: $10-20/month
# Services ECS (7): $50-100/month
# RDS PostgreSQL: $15-30/month
# ElastiCache Redis: $10-20/month
# ALB: $20/month
# Data Transfer: $5-15/month
# Total Estimate: $110-215/month

# To reduce costs:
# 1. Use Reserved Capacity for RDS
# 2. Scale down ECS task counts
# 3. Use smaller instance types
# 4. Set up auto-scaling rules
```

---

## Environment Variables Summary

```powershell
$Region = "us-east-1"
$ProjectName = "ecs-commerce-demo"
$Tag = "v1"
$Bucket_Name = "ecs-commerce-demo-terraform-state-bucket"
$AccountId = (aws sts get-caller-identity --query Account --output text)
$Registry = "$AccountId.dkr.ecr.$Region.amazonaws.com"
$ClusterName = "$ProjectName-cluster"
```

---

## GitHub Actions Setup

To enable automatic deployment with GitHub Actions:

1. Create OIDC provider in AWS
2. Create IAM role for GitHub Actions
3. Add AWS_ACCOUNT_ID secret to GitHub
4. Create `.github/workflows/deploy-ecs.yml` in your repo
5. Push changes to main branch to trigger deployment

---

## Post-Deployment Steps

- [ ] Configure custom domain in Route 53
- [ ] Set up SSL certificate in ACM
- [ ] Configure CloudWatch alarms
- [ ] Set up SNS notifications
- [ ] Create backup strategy
- [ ] Document API endpoints
- [ ] Set up monitoring dashboard
- [ ] Configure auto-scaling policies
- [ ] Set up CI/CD pipeline
- [ ] Train team on deployment process

