#!/usr/bin/env pwsh
<#
.SYNOPSIS
Automates GitHub Actions deployment setup for ECS Commerce Demo
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$GitHubUsername,

    [Parameter(Mandatory = $false)]
    [string]$GitHubRepo = "ecs-commerce-demo",

    [Parameter(Mandatory = $false)]
    [switch]$SkipOIDC
)

$OIDCProviderURL = "https://token.actions.githubusercontent.com"
$GitHubThumbprint = "6938fd4d98bab03faadb97b34396831e3780aea1"
$RoleName = "github-actions-ecs-deploy-role"
$PolicyName = "github-actions-ecs-deploy-policy"
$TrustPolicyFile = "infra/github-actions/github-oidc-trust-policy.json"
$DeployPolicyFile = "infra/github-actions/github-actions-deploy-policy.json"

function Write-Success { Write-Host "[OK] $args" -ForegroundColor Green }
function Write-Warning { Write-Host "[!] $args" -ForegroundColor Yellow }
function Write-MyError { Write-Host "[X] $args" -ForegroundColor Red }

# Step 1: Get AWS Account ID
Write-Host "=== Step 1: Retrieving AWS Account Information ===" -ForegroundColor Cyan
try {
    $AccountId = (aws sts get-caller-identity --query Account --output text)
    $CallerIdentity = aws sts get-caller-identity --output json | ConvertFrom-Json
    Write-Success "AWS Account ID: $AccountId"
    Write-Success "Current User: $($CallerIdentity.Arn)"
}
catch {
    Write-MyError "Failed to get AWS account ID"
    exit 1
}

# Step 2: Create OIDC Provider
if (-not $SkipOIDC) {
    Write-Host "`n=== Step 2: Creating OIDC Provider ===" -ForegroundColor Cyan
    $ExistingProviders = aws iam list-open-id-connect-providers --output json | ConvertFrom-Json
    $ProviderExists = $ExistingProviders.OpenIDConnectProviderList | Where-Object { $_.Arn -like "*token.actions.githubusercontent.com*" }
    
    if ($ProviderExists) {
        Write-Warning "OIDC provider already exists"
    }
    else {
        try {
            aws iam create-open-id-connect-provider `
                --url $OIDCProviderURL `
                --client-id-list "sts.amazonaws.com" `
                --thumbprint-list $GitHubThumbprint | Out-Null
            Write-Success "OIDC provider created"
        }
        catch {
            Write-MyError "Failed to create OIDC provider: $_"
            exit 1
        }
    }
}

# Step 3: Update Trust Policy
Write-Host "`n=== Step 3: Updating Trust Policy ===" -ForegroundColor Cyan
$TrustPolicy = @{
    Version = "2012-10-17"
    Statement = @(
        @{
            Sid    = "GitHubActionsOIDCTrust"
            Effect = "Allow"
            Principal = @{
                Federated = "arn:aws:iam::${AccountId}:oidc-provider/token.actions.githubusercontent.com"
            }
            Action = "sts:AssumeRoleWithWebIdentity"
            Condition = @{
                StringEquals = @{
                    "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
                }
                StringLike = @{
                    "token.actions.githubusercontent.com:sub" = "repo:${GitHubUsername}/${GitHubRepo}:environment:production"
                }
            }
        }
    )
}

$TrustPolicyDir = Split-Path -Path $TrustPolicyFile
if (-not (Test-Path $TrustPolicyDir)) {
    New-Item -ItemType Directory -Path $TrustPolicyDir -Force | Out-Null
}

$TrustPolicy | ConvertTo-Json -Depth 10 | Set-Content -Path $TrustPolicyFile
Write-Success "Trust policy updated"

# Step 4: Create or Update IAM Role
Write-Host "`n=== Step 4: Creating IAM Role ===" -ForegroundColor Cyan
$ExistingRole = aws iam get-role --role-name $RoleName --output json 2>$null | ConvertFrom-Json

if ($ExistingRole) {
    Write-Warning "Role already exists"
    $RoleArn = $ExistingRole.Role.Arn
}
else {
    try {
        $CreateRoleOutput = aws iam create-role `
            --role-name $RoleName `
            --assume-role-policy-document "file://$TrustPolicyFile" `
            --output json | ConvertFrom-Json
        
        $RoleArn = $CreateRoleOutput.Role.Arn
        Write-Success "Role created"
    }
    catch {
        Write-MyError "Failed to create role: $_"
        exit 1
    }
}

# Step 5: Attach Permissions Policy
Write-Host "`n=== Step 5: Attaching Permissions Policy ===" -ForegroundColor Cyan
if (-not (Test-Path $DeployPolicyFile)) {
    Write-MyError "Deploy policy file not found"
    exit 1
}

try {
    $DeployPolicyContent = Get-Content -Path $DeployPolicyFile -Raw
    aws iam put-role-policy `
        --role-name $RoleName `
        --policy-name $PolicyName `
        --policy-document $DeployPolicyContent | Out-Null
    Write-Success "Permissions policy attached"
}
catch {
    Write-MyError "Failed to attach policy: $_"
    exit 1
}

# Step 6: Display Configuration
Write-Host "`n=== GitHub Configuration Summary ===" -ForegroundColor Green
Write-Host "Copy these values to GitHub Settings`n"
Write-Host "GitHub Variables (Settings - Secrets and variables - Variables):`n"
Write-Host "  AWS_ACCOUNT_ID = $AccountId"
Write-Host "  AWS_REGION = us-east-1"
Write-Host "  PROJECT_NAME = ecs-commerce-demo"
Write-Host "  TF_STATE_BUCKET = ecs-commerce-demo-terraform-state-$(Get-Random -Minimum 10000 -Maximum 99999)"
Write-Host "  TF_STATE_KEY = production/terraform.tfstate"
Write-Host "  CLOUD_MAP_NAMESPACE = commerce.local"
Write-Host "  API_GATEWAY_STAGE = prod"
Write-Host "  AWS_ROLE_TO_ASSUME = $RoleArn`n"

Write-Host "GitHub Secrets (Settings - Secrets and variables - Secrets):`n"
Write-Host "  TF_VAR_db_password = Your secure database password`n"

Write-Host "Next Steps:`n"
Write-Host "1. Create production environment in GitHub"
Write-Host "2. Add the variables and secrets shown above"
Write-Host "3. Push code to GitHub main branch"
Write-Host "4. Run Bootstrap Terraform Backend workflow"
Write-Host "5. Run Deploy To ECS workflow`n"

Write-Success "AWS setup completed successfully!"
