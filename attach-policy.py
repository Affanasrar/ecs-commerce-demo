#!/usr/bin/env python3
"""
Attach permissions policy to GitHub Actions IAM role
"""
import json
import subprocess
import sys

role_name = "github-actions-ecs-deploy-role"
policy_name = "github-actions-ecs-deploy-policy"

policy = {
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "TerraformStateAndIdentity",
            "Effect": "Allow",
            "Action": ["s3:*", "sts:GetCallerIdentity"],
            "Resource": "*"
        },
        {
            "Sid": "ClassroomInfrastructureDeploy",
            "Effect": "Allow",
            "Action": [
                "apigateway:*",
                "ec2:*",
                "ecr:*",
                "ecs:*",
                "elasticache:*",
                "elasticloadbalancing:*",
                "iam:*",
                "logs:*",
                "rds:*",
                "route53:*",
                "servicediscovery:*"
            ],
            "Resource": "*"
        }
    ]
}

try:
    result = subprocess.run(
        ["aws", "iam", "put-role-policy",
         "--role-name", role_name,
         "--policy-name", policy_name,
         "--policy-document", json.dumps(policy)],
        capture_output=True,
        text=True
    )
    
    if result.returncode == 0:
        print("[OK] Permissions policy attached successfully")
        sys.exit(0)
    else:
        print(f"[ERROR] Failed to attach policy: {result.stderr}")
        sys.exit(1)
        
except Exception as e:
    print(f"[ERROR] {e}")
    sys.exit(1)
