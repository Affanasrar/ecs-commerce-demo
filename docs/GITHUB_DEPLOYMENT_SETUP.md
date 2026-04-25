# GitHub Deployment Setup Guide

This guide walks you through setting up GitHub Actions to automatically deploy your ECS application. The workflows are already configured in `.github/workflows/`—you just need to set up AWS and GitHub.

---

## **Overview of Setup Steps**

1. ✅ **AWS Setup** - Create OIDC provider and IAM role
2. ✅ **GitHub Setup** - Configure repository variables, secrets, and environment
3. ✅ **Bootstrap Terraform** - Initialize S3 state bucket
4. ✅ **Deploy** - Run the deployment workflow

**Total time: 30-45 minutes**

---

## **STEP 1: AWS OIDC Provider Setup (5 min)**

GitHub Actions uses OpenID Connect (OIDC) to securely authenticate with AWS without storing credentials in GitHub. This creates trust between GitHub and AWS.

### Step 1.1: Create OIDC Provider

```powershell
# Get your AWS Account ID
$AccountId = (aws sts get-caller-identity --query Account --output text)
Write-Host "Your AWS Account ID: $AccountId"

# Create OIDC provider for GitHub (only do this once!)
aws iam create-open-id-connect-provider `
  --url "https://token.actions.githubusercontent.com" `
  --client-id-list "sts.amazonaws.com" `
  --thumbprint-list "6938fd4d98bab03faadb97b34396831e3780aea1"

# Verify it was created
aws iam list-open-id-connect-providers
```

**Expected output:** You should see the GitHub OIDC provider listed.

---

## **STEP 2: Create GitHub Actions IAM Role (5 min)**

### Step 2.1: Update Trust Policy

Edit `infra/github-actions/github-oidc-trust-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "GitHubActionsOIDCTrust",
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::YOUR_AWS_ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:YOUR_GITHUB_USERNAME/ecs-commerce-demo:environment:production"
        }
      }
    }
  ]
}
```

**Replace:**
- `YOUR_AWS_ACCOUNT_ID` - Your AWS account ID (from Step 1.1)
- `YOUR_GITHUB_USERNAME` - Your GitHub username
- `ecs-commerce-demo` - Your repository name (if different)

### Step 2.2: Create IAM Role

From the `infra/github-actions/` directory:

```powershell
# Create the IAM role
aws iam create-role `
  --role-name github-actions-ecs-deploy-role `
  --assume-role-policy-document file://github-oidc-trust-policy.json

# Attach the deployment permissions policy
aws iam put-role-policy `
  --role-name github-actions-ecs-deploy-role `
  --policy-name github-actions-ecs-deploy-policy `
  --policy-document file://github-actions-deploy-policy.json

# Get the role ARN (save this!)
$RoleArn = (aws iam get-role --role-name github-actions-ecs-deploy-role --query 'Role.Arn' --output text)
Write-Host "Role ARN: $RoleArn"
```

**Example output:** `arn:aws:iam::599151709768:role/github-actions-ecs-deploy-role`

---

## **STEP 3: GitHub Repository Configuration (10 min)**

### Step 3.1: Create GitHub Environment

1. Go to your GitHub repository: `https://github.com/YOUR_USERNAME/ecs-commerce-demo`
2. Click **Settings** → **Environments** → **New environment**
3. Name it: `production`
4. Click **Create environment**

### Step 3.2: Configure GitHub Variables

In your repository settings, go to **Settings** → **Secrets and variables** → **Variables** and create these:

| Variable Name | Value | Notes |
|---|---|---|
| `AWS_ACCOUNT_ID` | Your AWS Account ID | From Step 1.1 |
| `AWS_REGION` | `us-east-1` | Or your preferred region |
| `PROJECT_NAME` | `ecs-commerce-demo` | Use your project name |
| `TF_STATE_BUCKET` | `YOUR_PROJECT-terraform-state-RANDOM` | Unique S3 bucket name |
| `TF_STATE_KEY` | `production/terraform.tfstate` | Path within bucket |
| `CLOUD_MAP_NAMESPACE` | `commerce.local` | Service discovery namespace |
| `API_GATEWAY_STAGE` | `prod` | API Gateway stage name |
| `AWS_ROLE_TO_ASSUME` | The IAM Role ARN from Step 2.2 | `arn:aws:iam::...` |

**Example TF_STATE_BUCKET:** `ecs-commerce-demo-terraform-state-abc123xyz`

### Step 3.3: Configure GitHub Secrets

Go to **Settings** → **Secrets and variables** → **Secrets** and create these:

| Secret Name | Value |
|---|---|
| `TF_VAR_db_password` | A strong database password (e.g., `ChangeMe123!@Secure`) |

**⚠️ Important:** Keep this password secure! You'll need it to connect to RDS.

---

## **STEP 4: Push Code to GitHub (5 min)**

If you haven't already pushed your code to GitHub:

```powershell
# Initialize git (if not already done)
git init

# Add all files
git add .

# Commit
git commit -m "Initial ECS deployment configuration"

# Add remote repository
git remote add origin https://github.com/YOUR_USERNAME/ecs-commerce-demo.git

# Push to main branch
git branch -M main
git push -u origin main
```

---

## **STEP 5: Bootstrap Terraform Backend (5 min)**

Before deploying, you need to create the S3 bucket for Terraform state:

1. Go to your GitHub repository
2. Click **Actions** tab
3. Find **"Bootstrap Terraform Backend"** workflow
4. Click **Run workflow** → **Run workflow**
5. Wait for it to complete (should take ~1 minute)

**What it does:** Creates S3 bucket, enables versioning, encryption, and blocks public access.

---

## **STEP 6: Deploy Your Application (15 min)**

### Deploy Option A: Automatic (Recommended)

Just push to `main` branch:

```powershell
# Make any changes, then commit and push
git add .
git commit -m "Deploy to ECS"
git push origin main
```

The **Deploy To ECS** workflow will automatically trigger! 🚀

### Deploy Option B: Manual Trigger

1. Go to **Actions** tab
2. Click **"Deploy To ECS"** workflow
3. Click **Run workflow** → **Run workflow** button
4. (Optional) Enter a specific image tag or leave blank for commit SHA
5. Wait for deployment to complete

---

## **Workflow Files Explained**

| Workflow | Trigger | Purpose |
|---|---|---|
| **ci.yml** | Pull requests | Validates Terraform and Docker builds |
| **deploy.yml** | Push to `main` or manual | Deploys to ECS via Terraform |
| **bootstrap-terraform-backend.yml** | Manual only | Creates Terraform S3 state bucket |
| **destroy.yml** | Manual only | Destroys all AWS resources (careful!) |

---

## **Monitoring Deployment**

1. Go to **Actions** tab in GitHub
2. Click on the active workflow run
3. Expand **"Apply Terraform, Push Images, Update ECS"** job
4. Watch the steps execute in real-time

**Key steps:**
- ✅ Check out repository
- ✅ Configure AWS credentials
- ✅ Run Terraform (creates/updates infrastructure)
- ✅ Build Docker images
- ✅ Push to ECR
- ✅ Update ECS services

---

## **Troubleshooting**

### ❌ Error: "Terraform state bucket not found"
**Solution:** Run the "Bootstrap Terraform Backend" workflow first

### ❌ Error: "AssumeRoleUnauthorizedOperation"
**Solution:** Verify:
- OIDC provider exists: `aws iam list-open-id-connect-providers`
- Trust policy matches your repo: Check `github-oidc-trust-policy.json`
- Role ARN is correct in GitHub variables

### ❌ Error: "TF_VAR_db_password GitHub secret is required"
**Solution:** Add the secret in GitHub Settings → Secrets and variables

### ❌ Workflow stuck or timing out
**Solution:** 
- Check GitHub Actions usage limits
- Try re-running the workflow
- Check CloudWatch logs in AWS console

---

## **Next Steps After Deployment**

1. ✅ Get your application URL from CloudFormation outputs
2. ✅ Test the frontend: Visit the URL in a browser
3. ✅ Monitor logs: AWS Console → CloudWatch → Log Groups
4. ✅ Set up monitoring and alerts

---

## **Useful AWS CLI Commands**

```powershell
# View deployment status
aws ecs describe-services --cluster ecs-commerce-demo-cluster --services frontend gateway catalog

# View logs
aws logs tail /ecs/ecs-commerce-demo-frontend --follow

# Update environment variable for a service
aws ecs update-service --cluster ecs-commerce-demo-cluster --service frontend --force-new-deployment

# Rollback to previous task definition
aws ecs update-service --cluster ecs-commerce-demo-cluster --service frontend --task-definition ecs-commerce-demo-frontend:1
```

---

## **Quick Reference Checklist**

- [ ] AWS OIDC provider created
- [ ] IAM role created (`github-actions-ecs-deploy-role`)
- [ ] GitHub environment `production` created
- [ ] GitHub variables configured (8 variables)
- [ ] GitHub secret configured (1 secret)
- [ ] Code pushed to GitHub main branch
- [ ] Bootstrap workflow executed successfully
- [ ] Deploy workflow triggered and completed

Once all steps are complete, you have a fully automated CI/CD pipeline! 🎉
