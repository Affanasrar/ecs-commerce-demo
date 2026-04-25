# GitHub Deployment - Complete Setup Instructions

## ✅ AWS Setup - COMPLETED

Your AWS setup is ready:

- **OIDC Provider**: ✓ Created for GitHub Actions
- **IAM Role**: `github-actions-ecs-deploy-role` ✓ Created  
- **Role ARN**: `arn:aws:iam::599151709768:role/github-actions-ecs-deploy-role`
- **Trust Policy**: ✓ Updated for `Affanasrar/ecs-commerce-demo`

---

## 🔧 STEP 1: Create GitHub Environment

This environment will hold your production deployment configuration.

1. Go to your repository: https://github.com/Affanasrar/ecs-commerce-demo
2. Click **Settings** (top right)
3. Click **Environments** (left sidebar)
4. Click **New environment**
5. Enter name: `production`
6. Click **Create environment**

---

## 📋 STEP 2: Add GitHub Variables

Now add the configuration variables to your `production` environment:

1. In the `production` environment, click **Add variable**
2. Create each variable (copy-paste the values below):

| Variable Name | Value |
|---|---|
| `AWS_ACCOUNT_ID` | `599151709768` |
| `AWS_REGION` | `us-east-1` |
| `PROJECT_NAME` | `ecs-commerce-demo` |
| `TF_STATE_BUCKET` | `ecs-commerce-demo-terraform-state-abc123` (use a unique name) |
| `TF_STATE_KEY` | `production/terraform.tfstate` |
| `CLOUD_MAP_NAMESPACE` | `commerce.local` |
| `API_GATEWAY_STAGE` | `prod` |
| `AWS_ROLE_TO_ASSUME` | `arn:aws:iam::599151709768:role/github-actions-ecs-deploy-role` |

**For TF_STATE_BUCKET**: Create a unique name by replacing `abc123` with random characters (e.g., `ecs-commerce-demo-terraform-state-x7k9m2`)

---

## 🔐 STEP 3: Add GitHub Secret

1. In repository settings, click **Secrets and variables** → **Actions**
2. Click **New repository secret**
3. Create this secret:

| Secret Name | Value |
|---|---|
| `TF_VAR_db_password` | `ChangeMe123!Secure` (use your own strong password) |

**Important**: Save this password! You'll need it to connect to your RDS database.

---

## 📂 STEP 4: Push Code to GitHub

Initialize Git and push your code to GitHub:

```powershell
cd D:\ecs_deployment_class-main

# Initialize git
git config --global user.email "your-email@example.com"
git config --global user.name "Your Name"
git init

# Add all files
git add .

# Create initial commit
git commit -m "Initial ECS deployment configuration"

# Add GitHub remote
git remote add origin https://github.com/Affanasrar/ecs-commerce-demo.git

# Set main branch and push
git branch -M main
git push -u origin main
```

---

## 🚀 STEP 5: Bootstrap Terraform Backend

Before deploying, create the S3 bucket for Terraform state:

1. Go to your repository: https://github.com/Affanasrar/ecs-commerce-demo
2. Click **Actions** tab
3. Select **Bootstrap Terraform Backend** workflow (left sidebar)
4. Click **Run workflow** button
5. Select branch: `main`
6. Click **Run workflow**
7. Wait for it to complete (~1 minute)

**What it does**: Creates S3 bucket, enables versioning, encryption, and blocks public access.

---

## 🎯 STEP 6: Deploy Application

After Bootstrap completes successfully, deploy your application:

### Option A: Automatic (Recommended)
Just push to main branch:
```powershell
git add .
git commit -m "Trigger deployment"
git push origin main
```
The **Deploy To ECS** workflow will automatically run!

### Option B: Manual Trigger
1. Go to **Actions** tab
2. Select **Deploy To ECS** workflow
3. Click **Run workflow**
4. Click **Run workflow**
5. Watch the deployment in real-time

---

## 📊 Monitor Your Deployment

1. Go to **Actions** tab
2. Click on the active **Deploy To ECS** run
3. Expand the **Apply Terraform, Push Images, Update ECS** job
4. Watch these key steps:
   - ✓ Validate GitHub configuration
   - ✓ Configure AWS credentials
   - ✓ Run Terraform (creates infrastructure)
   - ✓ Build Docker images
   - ✓ Push to ECR
   - ✓ Update ECS services

---

## ✅ Deployment Success Checklist

After deployment completes:

- [ ] GitHub Actions workflow shows ✓ (green checkmark)
- [ ] All steps completed without errors
- [ ] Infrastructure created in AWS Console
- [ ] Docker images pushed to ECR
- [ ] ECS services updated with new images

---

## 🔍 Troubleshooting

### "Terraform state bucket not found"
**Solution**: Run the "Bootstrap Terraform Backend" workflow first

### "AssumeRoleUnauthorizedOperation"
**Solution**: Verify that:
- IAM Role: `github-actions-ecs-deploy-role` exists in AWS
- Role ARN matches the `AWS_ROLE_TO_ASSUME` variable

### "TF_VAR_db_password secret is required"
**Solution**: Add the secret in GitHub Settings → Secrets

### "Workflow stuck or timing out"
**Solution**:
- Check GitHub Actions usage (2000 min/month free)
- Re-run the workflow
- Check CloudWatch logs in AWS Console

---

## 🎉 Next Steps After Deployment

1. ✓ Get your application URL from CloudFormation outputs
2. ✓ Test the frontend by visiting the URL
3. ✓ Check logs: AWS Console → CloudWatch → Log Groups
4. ✓ Set up monitoring and alerts

---

## 📚 Useful AWS CLI Commands

```powershell
# View ECS services
aws ecs describe-services --cluster ecs-commerce-demo-cluster `
  --services frontend gateway catalog --region us-east-1

# View CloudWatch logs
aws logs tail /ecs/ecs-commerce-demo-frontend --follow --region us-east-1

# Force redeploy service
aws ecs update-service --cluster ecs-commerce-demo-cluster `
  --service frontend --force-new-deployment --region us-east-1

# List ECR repositories
aws ecr describe-repositories --region us-east-1
```

---

## 🔐 Reference Information

- **AWS Account ID**: 599151709768
- **IAM Role**: github-actions-ecs-deploy-role
- **Role ARN**: arn:aws:iam::599151709768:role/github-actions-ecs-deploy-role
- **OIDC Provider**: token.actions.githubusercontent.com
- **Region**: us-east-1

---

## Quick Command Summary

```powershell
# Configure Git
git config --global user.email "your-email@example.com"
git config --global user.name "Your Name"

# Initialize and push
git init
git add .
git commit -m "Initial commit"
git remote add origin https://github.com/Affanasrar/ecs-commerce-demo.git
git branch -M main
git push -u origin main

# View deployment logs
aws logs tail /ecs/ecs-commerce-demo-frontend --follow
```

---

**You're all set!** Follow the steps above and your ECS deployment will be automated through GitHub Actions.
