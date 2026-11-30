# Bootstrap: manages the GitHub OIDC role that the P3 pipeline uses to deploy TFP1.
# Run once locally with your own AWS credentials (not from the pipeline):
#   cd bootstrap && terraform init && terraform plan && terraform apply
# Kept outside TFP1/ so the pipeline's destroy never deletes its own role.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.68"
    }
  }

  backend "s3" {
    bucket  = "tfstate-p1-backend"
    key     = "bootstrap/iam.tfstate"
    region  = "us-east-1"
    encrypt = true
  }
}

provider "aws" {
  region = "us-east-1"
}

locals {
  account_id = "946509368278"
}

# GitHub's OIDC provider already exists in the account
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

# The role already exists (created in the console), so bring it under Terraform
import {
  to = aws_iam_role.github_oidc
  id = "GithubOIDC-TerraformRole"
}

# Role GitHub Actions assumes through OIDC (main branch of the P3 repo only)
resource "aws_iam_role" "github_oidc" {
  name                 = "GithubOIDC-TerraformRole"
  max_session_duration = 3600

  assume_role_policy = templatefile("${path.module}/policies/trust-policy.json", {
    oidc_provider_arn = data.aws_iam_openid_connect_provider.github.arn
  })
}

# Custom policy: only the one IAM role + instance profile that TFP1 creates
resource "aws_iam_policy" "terraform_iam" {
  name        = "P3-Terraform-IAM"
  description = "Lets the pipeline manage only the P1 EC2 SSM role and instance profile"
  policy = templatefile("${path.module}/policies/terraform-iam.json", {
    account_id = local.account_id
  })
}

# Custom policy: only the Terraform state bucket
resource "aws_iam_policy" "terraform_state" {
  name        = "P3-Terraform-State-S3"
  description = "Lets the pipeline read and write Terraform state only"
  policy      = file("${path.module}/policies/terraform-state-s3.json")
}

# The ONLY policies attached to the role. Anything else attached by hand gets removed.
resource "aws_iam_role_policy_attachments_exclusive" "github_oidc" {
  role_name = aws_iam_role.github_oidc.name
  policy_arns = [
    "arn:aws:iam::aws:policy/AmazonEC2FullAccess", # EC2, VPC, ELB, Auto Scaling, CloudWatch
    aws_iam_policy.terraform_iam.arn,
    aws_iam_policy.terraform_state.arn,
  ]
}
