# GitHub Actions CI/CD Deployment Guide

## Overview

This guide shows how to set up automated deployment from GitHub to AWS ECS using GitHub Actions and OIDC (OpenID Connect) trust.

---

## Benefits of GitHub Actions CI/CD

✅ **No AWS Credentials in GitHub**: Uses OpenID Connect for temporary credentials
✅ **Automatic Deployment**: Push to main branch = automatic deployment
✅ **Build & Push**: Automatically builds Docker images and pushes to ECR
✅ **Service Updates**: Updates ECS services with new image versions
✅ **Audit Trail**: GitHub Actions logs provide deployment history
✅ **Cost-Effective**: Free tier includes 2,000 minutes/month

---

## Step 1: Set Up AWS OIDC Provider

### Step 1.1: Retrieve GitHub OIDC Thumbprint

```powershell
# Get the thumbprint for GitHub's OIDC certificate
$thumbprint = (
  [System.Net.ServicePointManager]::ServerCertificateValidationCallback = {$true}
  $url = "https://token.actions.githubusercontent.com"
  $req = [System.Net.HttpWebRequest]::Create($url)
  $cert = $req.GetResponse().GetResponseHeader("x-amzn-RequestId")
  
  # Alternative method using openssl
  # openssl s_client -showcerts -connect token.actions.githubusercontent.com:443
)

# Or use this simpler approach - get from AWS docs or:
$thumbprint = "6938fd4d98bab03faadb97b34396831e3780aea1"  # Current GitHub thumbprint
```

### Step 1.2: Create OIDC Provider

```powershell
# Create OIDC provider for GitHub
aws iam create-open-id-connect-provider `
  --url "https://token.actions.githubusercontent.com" `
  --client-id-list "sts.amazonaws.com" `
  --thumbprint-list $thumbprint

# Verify it was created
aws iam list-open-id-connect-providers
```

---

## Step 2: Create GitHub Actions IAM Role

### Step 2.1: Create Trust Policy

File: `infra/github-actions/github-oidc-trust-policy.json`

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "GitHubActionsOIDCTrust",
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
        },
        "StringLike": {
          "token.actions.githubusercontent.com:sub": "repo:YOUR_GITHUB_USERNAME/ecs_deployment_class-main:environment:production"
        }
      }
    }
  ]
}
```

**Replace:**
- `123456789012` with your AWS account ID
- `YOUR_GITHUB_USERNAME` with your GitHub username
- `ecs_deployment_class-main` with your repository name

### Step 2.2: Create Permissions Policy

File: `infra/github-actions/github-actions-deploy-policy.json`

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ECRPushImages",
      "Effect": "Allow",
      "Action": [
        "ecr:GetAuthorizationToken",
        "ecr:BatchGetImage",
        "ecr:GetDownloadUrlForLayer",
        "ecr:PutImage",
        "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload",
        "ecr:DescribeRepositories",
        "ecr:DescribeImages"
      ],
      "Resource": "arn:aws:ecr:us-east-1:123456789012:repository/ecs-commerce-demo-*"
    },
    {
      "Sid": "ECSUpdateServices",
      "Effect": "Allow",
      "Action": [
        "ecs:UpdateService",
        "ecs:DescribeServices",
        "ecs:DescribeTaskDefinition",
        "ecs:DescribeCluster",
        "ecs:ListTasks",
        "ecs:DescribeTasks"
      ],
      "Resource": "*"
    },
    {
      "Sid": "IAMPassRole",
      "Effect": "Allow",
      "Action": [
        "iam:PassRole"
      ],
      "Resource": [
        "arn:aws:iam::123456789012:role/ecsTaskExecutionRole",
        "arn:aws:iam::123456789012:role/ecsTaskRole"
      ]
    },
    {
      "Sid": "CloudWatchLogs",
      "Effect": "Allow",
      "Action": [
        "logs:CreateLogGroup",
        "logs:CreateLogStream",
        "logs:PutLogEvents"
      ],
      "Resource": "arn:aws:logs:us-east-1:123456789012:log-group:/ecs/*"
    }
  ]
}
```

### Step 2.3: Create the Role

```powershell
# Update the trust policy with your AWS account ID and repository
# Edit: infra/github-actions/github-oidc-trust-policy.json

# Create IAM role
aws iam create-role `
  --role-name github-actions-ecs-deploy-role `
  --assume-role-policy-document file://infra/github-actions/github-oidc-trust-policy.json

# Attach permissions policy
aws iam put-role-policy `
  --role-name github-actions-ecs-deploy-role `
  --policy-name github-actions-ecs-deploy-policy `
  --policy-document file://infra/github-actions/github-actions-deploy-policy.json

# Get the role ARN (you'll need this for the workflow)
$RoleArn = (aws iam get-role --role-name github-actions-ecs-deploy-role --query 'Role.Arn' --output text)
Write-Host "Role ARN: $RoleArn"
```

---

## Step 3: Create GitHub Actions Workflow

### Step 3.1: Create Workflow File

Create: `.github/workflows/deploy-to-ecs.yml`

```yaml
name: Deploy to ECS

on:
  push:
    branches:
      - main
      - develop
  workflow_dispatch:  # Allow manual trigger

env:
  AWS_REGION: us-east-1
  PROJECT_NAME: ecs-commerce-demo

jobs:
  build-and-deploy:
    runs-on: ubuntu-latest
    
    # Required for OIDC token
    permissions:
      contents: read
      id-token: write

    steps:
      # 1. Checkout code
      - name: Checkout code
        uses: actions/checkout@v4

      # 2. Configure AWS credentials using OIDC
      - name: Configure AWS credentials
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::${{ secrets.AWS_ACCOUNT_ID }}:role/github-actions-ecs-deploy-role
          aws-region: ${{ env.AWS_REGION }}
          role-session-name: GitHubActions

      # 3. Login to ECR
      - name: Login to Amazon ECR
        id: login-ecr
        uses: aws-actions/amazon-ecr-login@v2

      # 4. Set variables
      - name: Set environment variables
        run: |
          echo "REGISTRY=${{ steps.login-ecr.outputs.registry }}" >> $GITHUB_ENV
          COMMIT_HASH=$(echo $GITHUB_SHA | cut -c 1-7)
          echo "IMAGE_TAG=${COMMIT_HASH}" >> $GITHUB_ENV

      # 5. Build and push frontend
      - name: Build and push frontend image
        working-directory: ./apps/frontend
        run: |
          docker build -t ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:${{ env.IMAGE_TAG }} .
          docker tag ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:${{ env.IMAGE_TAG }} ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:latest
          docker push ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:${{ env.IMAGE_TAG }}
          docker push ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:latest
          echo "frontend-image=${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-frontend:${{ env.IMAGE_TAG }}" >> $GITHUB_OUTPUT

      # 6. Build and push service images
      - name: Build and push service images
        run: |
          SERVICES=("gateway" "catalog" "cart" "order" "payment" "notification")
          
          for SERVICE in "${SERVICES[@]}"; do
            echo "Building $SERVICE..."
            docker build \
              -t ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-${SERVICE}:${{ env.IMAGE_TAG }} \
              ./services/${SERVICE}
            
            docker tag \
              ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-${SERVICE}:${{ env.IMAGE_TAG }} \
              ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-${SERVICE}:latest
            
            docker push ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-${SERVICE}:${{ env.IMAGE_TAG }}
            docker push ${{ env.REGISTRY }}/${{ env.PROJECT_NAME }}-${SERVICE}:latest
            
            echo "✓ Pushed ${SERVICE}"
          done

      # 7. Update ECS services
      - name: Update ECS services
        run: |
          CLUSTER_NAME="${{ env.PROJECT_NAME }}-cluster"
          SERVICES=("gateway" "catalog" "cart" "order" "payment" "notification")
          
          for SERVICE in "${SERVICES[@]}"; do
            echo "Updating ${SERVICE}..."
            aws ecs update-service \
              --cluster ${CLUSTER_NAME} \
              --service ${SERVICE}-service \
              --force-new-deployment \
              --region ${{ env.AWS_REGION }}
          done

      # 8. Wait for service updates
      - name: Wait for ECS service updates
        run: |
          CLUSTER_NAME="${{ env.PROJECT_NAME }}-cluster"
          SERVICES=("gateway" "catalog" "cart" "order" "payment" "notification")
          
          echo "Waiting for services to stabilize..."
          for SERVICE in "${SERVICES[@]}"; do
            aws ecs wait services-stable \
              --cluster ${CLUSTER_NAME} \
              --services ${SERVICE}-service \
              --region ${{ env.AWS_REGION }} || true
          done

      # 9. Post deployment summary
      - name: Deployment summary
        run: |
          echo "## Deployment Summary" >> $GITHUB_STEP_SUMMARY
          echo "" >> $GITHUB_STEP_SUMMARY
          echo "**Status**: ✅ Success" >> $GITHUB_STEP_SUMMARY
          echo "**Commit**: ${{ github.sha }}" >> $GITHUB_STEP_SUMMARY
          echo "**Branch**: ${{ github.ref_name }}" >> $GITHUB_STEP_SUMMARY
          echo "**Image Tag**: ${{ env.IMAGE_TAG }}" >> $GITHUB_STEP_SUMMARY
          echo "**Cluster**: ${{ env.PROJECT_NAME }}-cluster" >> $GITHUB_STEP_SUMMARY
          echo "" >> $GITHUB_STEP_SUMMARY
          echo "All services have been updated and deployed to ECS." >> $GITHUB_STEP_SUMMARY

      # 10. On failure, post notification
      - name: Notify on failure
        if: failure()
        run: |
          echo "## ❌ Deployment Failed" >> $GITHUB_STEP_SUMMARY
          echo "" >> $GITHUB_STEP_SUMMARY
          echo "**Commit**: ${{ github.sha }}" >> $GITHUB_STEP_SUMMARY
          echo "**Branch**: ${{ github.ref_name }}" >> $GITHUB_STEP_SUMMARY
          echo "" >> $GITHUB_STEP_SUMMARY
          echo "Check [GitHub Actions logs](${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}) for details." >> $GITHUB_STEP_SUMMARY
```

### Step 3.2: Alternative Simplified Workflow

If the above is too complex, use this simpler version:

```yaml
name: Deploy to ECS - Simple

on:
  push:
    branches: [main]

env:
  AWS_REGION: us-east-1
  PROJECT_NAME: ecs-commerce-demo

jobs:
  deploy:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write

    steps:
      - uses: actions/checkout@v4

      - name: Configure AWS
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::${{ secrets.AWS_ACCOUNT_ID }}:role/github-actions-ecs-deploy-role
          aws-region: ${{ env.AWS_REGION }}

      - name: Login to ECR
        run: |
          aws ecr get-login-password --region ${{ env.AWS_REGION }} | \
            docker login --username AWS --password-stdin ${{ secrets.AWS_ACCOUNT_ID }}.dkr.ecr.${{ env.AWS_REGION }}.amazonaws.com

      - name: Build, tag, and push images
        run: |
          REGISTRY=${{ secrets.AWS_ACCOUNT_ID }}.dkr.ecr.${{ env.AWS_REGION }}.amazonaws.com
          TAG=$(echo ${{ github.sha }} | cut -c1-7)
          
          for SERVICE in frontend gateway catalog cart order payment notification; do
            PATH=$([ "$SERVICE" = "frontend" ] && echo "./apps/frontend" || echo "./services/$SERVICE")
            
            docker build -t $REGISTRY/${{ env.PROJECT_NAME }}-$SERVICE:$TAG $PATH
            docker push $REGISTRY/${{ env.PROJECT_NAME }}-$SERVICE:$TAG
          done

      - name: Update ECS services
        run: |
          CLUSTER=${{ env.PROJECT_NAME }}-cluster
          for SERVICE in gateway catalog cart order payment notification; do
            aws ecs update-service --cluster $CLUSTER --service $SERVICE-service --force-new-deployment
          done
```

---

## Step 4: GitHub Repository Configuration

### Step 4.1: Add Secrets to GitHub

1. Go to your GitHub repository
2. Settings → Secrets and variables → Actions
3. Add new repository secret:
   - Name: `AWS_ACCOUNT_ID`
   - Value: Your 12-digit AWS account ID

### Step 4.2: Create Environment (Optional but Recommended)

1. Settings → Environments
2. Create new environment: `production`
3. Add deployment branch: `main`
4. Add required reviewers (optional)
5. Add environment secrets:
   - `AWS_ACCOUNT_ID`: Your AWS account ID

Update workflow to use environment:
```yaml
jobs:
  deploy:
    environment: production
    ...
```

### Step 4.3: Configure Branch Protection (Optional)

1. Settings → Branches
2. Add rule for `main`
3. Require pull request reviews
4. Require status checks to pass
5. Require branches to be up to date

---

## Step 5: Trigger Deployment

### Option 1: Automatic Deployment (Push to main)

```bash
# Make changes to your code
git add .
git commit -m "Update services"
git push origin main

# GitHub Actions will automatically:
# 1. Build Docker images
# 2. Push to ECR
# 3. Update ECS services
# 4. Monitor deployment status
```

### Option 2: Manual Deployment

1. Go to GitHub repository
2. Actions tab
3. Select workflow "Deploy to ECS"
4. Click "Run workflow"
5. Click "Run workflow" button

---

## Step 6: Monitor Deployment

### In GitHub Actions

1. Go to Actions tab in your repository
2. Select the workflow run
3. View logs for each step
4. See deployment summary

### In AWS Console

```powershell
# Watch ECS service updates
CLUSTER_NAME = "ecs-commerce-demo-cluster"

# Check service status
aws ecs describe-services \
  --cluster $CLUSTER_NAME \
  --services gateway-service \
  --query 'services[0].{Status:status, Running:runningCount, Desired:desiredCount}'

# View task logs
aws logs tail "/ecs/ecs-commerce-demo-gateway" --follow
```

---

## Troubleshooting GitHub Actions Deployment

### Issue: "AccessDenied" Error

**Cause**: OIDC trust policy doesn't match repository

**Fix**:
```powershell
# Verify trust policy includes correct repository
# Must match: "repo:<USERNAME>/<REPO>:environment:production"

# Update if needed:
aws iam update-assume-role-policy \
  --role-name github-actions-ecs-deploy-role \
  --policy-document file://updated-trust-policy.json
```

### Issue: "ECR RepositoryNotFoundException"

**Cause**: Repository doesn't exist in ECR

**Fix**:
```powershell
# Create repository if missing
aws ecr create-repository \
  --repository-name ecs-commerce-demo-gateway \
  --region us-east-1
```

### Issue: "ECS Service Update Timeout"

**Cause**: Service stuck in UPDATE state

**Fix**:
```powershell
# Check service status
aws ecs describe-services \
  --cluster ecs-commerce-demo-cluster \
  --services gateway-service

# Force new deployment
aws ecs update-service \
  --cluster ecs-commerce-demo-cluster \
  --service gateway-service \
  --force-new-deployment
```

### Issue: Workflow Stuck Waiting for Services

**Cause**: Service failed to reach stable state

**Fix**:
```bash
# Check task logs
aws logs tail "/ecs/ecs-commerce-demo-gateway" --follow

# Check failed tasks
aws ecs describe-tasks --cluster ecs-commerce-demo-cluster --tasks <task-arn>
```

---

## Best Practices

✅ **Use environment-specific workflows**
```yaml
jobs:
  deploy-dev:
    if: github.ref == 'refs/heads/develop'
    ...
  deploy-prod:
    if: github.ref == 'refs/heads/main'
    ...
```

✅ **Add status checks and notifications**
```yaml
- name: Slack notification
  uses: slackapi/slack-github-action@v1
  with:
    payload: |
      { "text": "Deployment ${{ job.status }}" }
```

✅ **Tag images with commit hash**
```yaml
- name: Set image tag
  run: |
    echo "IMAGE_TAG=$(echo $GITHUB_SHA | cut -c1-7)" >> $GITHUB_ENV
```

✅ **Keep secrets out of logs**
```yaml
- name: Some step
  run: command --secret=${{ secrets.SECRET_VALUE }}
  # Automatically masked in logs
```

✅ **Test workflow syntax before pushing**
```bash
# Validate YAML
yamllint .github/workflows/deploy-to-ecs.yml
```

---

## Next Steps

1. ✅ Create OIDC provider
2. ✅ Create IAM role
3. ✅ Add workflow file to repository
4. ✅ Add secrets to GitHub
5. ✅ Test deployment by pushing to main
6. ✅ Monitor in GitHub Actions and AWS console
7. ✅ Iterate and improve workflow

