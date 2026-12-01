# Organization-level guardrails, applied once from the management account.
# In the AWS European Sovereign Cloud this is a separate organization in the
# aws-eusc partition; the code is partition-aware so it also works in an EU
# region of the commercial partition.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.20" # 6.x is the first major with native aws-eusc support
    }
  }
}

provider "aws" {
  region = var.region
}

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

locals {
  p       = data.aws_partition.current.partition
  account = data.aws_caller_identity.current.account_id
  # The break-glass / pipeline role allowed to change protected settings.
  admin_role_arn = "arn:${local.p}:iam::*:role/${var.platform_admin_role_name}"
}

# ---------------------------------------------------------------------------
# Organization and OUs
# ---------------------------------------------------------------------------
resource "aws_organizations_organization" "this" {
  feature_set                   = "ALL"
  enabled_policy_types          = ["SERVICE_CONTROL_POLICY"]
  aws_service_access_principals = ["cloudtrail.amazonaws.com"]
}

resource "aws_organizations_organizational_unit" "security" {
  name      = "security"
  parent_id = aws_organizations_organization.this.roots[0].id
}

resource "aws_organizations_organizational_unit" "workloads" {
  name      = "workloads"
  parent_id = aws_organizations_organization.this.roots[0].id
}

# Optional: create member accounts (data, training, serving, log archive).
resource "aws_organizations_account" "member" {
  for_each = var.accounts

  name      = each.key
  email     = each.value.email
  parent_id = each.value.ou == "security" ? aws_organizations_organizational_unit.security.id : aws_organizations_organizational_unit.workloads.id

  close_on_deletion = false
  lifecycle {
    prevent_destroy = true
  }
}

# ---------------------------------------------------------------------------
# Service control policies — they apply to every principal in member accounts,
# including their administrators. This is what makes residency enforceable,
# not just a convention.
# ---------------------------------------------------------------------------

# 1. Data residency: no API call may target a region outside the allow list.
#    Global services (IAM, STS, Organizations, support, billing) are exempt
#    because they have no regional endpoint choice.
resource "aws_organizations_policy" "eu_regions_only" {
  name        = "eu-regions-only"
  description = "Deny any request to a region outside the EU allow list"
  type        = "SERVICE_CONTROL_POLICY"
  content = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "DenyNonEuRegions"
      Effect = "Deny"
      NotAction = [
        "iam:*", "sts:*", "organizations:*", "support:*", "account:*",
        "billing:*", "budgets:*", "ce:*", "health:*", "trustedadvisor:*",
      ]
      Resource  = "*"
      Condition = { StringNotEquals = { "aws:RequestedRegion" = var.allowed_regions } }
    }]
  })
}

# 2. Audit trail and keys cannot be switched off from inside an account.
resource "aws_organizations_policy" "protect_controls" {
  name        = "protect-security-controls"
  description = "Protect CloudTrail, KMS keys and org membership"
  type        = "SERVICE_CONTROL_POLICY"
  content = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "ProtectAuditTrail"
        Effect    = "Deny"
        Action    = ["cloudtrail:StopLogging", "cloudtrail:DeleteTrail", "cloudtrail:UpdateTrail", "cloudtrail:PutEventSelectors"]
        Resource  = "*"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.admin_role_arn } }
      },
      {
        # Disabling or deleting a KMS key makes data unreadable. Only the
        # platform admin role may do it, and every attempt is in CloudTrail.
        Sid       = "ProtectKeys"
        Effect    = "Deny"
        Action    = ["kms:ScheduleKeyDeletion", "kms:DisableKey", "kms:PutKeyPolicy"]
        Resource  = "*"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.admin_role_arn } }
      },
      {
        Sid      = "StayInOrganization"
        Effect   = "Deny"
        Action   = ["organizations:LeaveOrganization"]
        Resource = "*"
      },
      {
        Sid       = "NoRootUser"
        Effect    = "Deny"
        Action    = "*"
        Resource  = "*"
        Condition = { StringLike = { "aws:PrincipalArn" = "arn:${local.p}:iam::*:root" } }
      }
    ]
  })
}

resource "aws_organizations_policy_attachment" "eu_regions_only" {
  policy_id = aws_organizations_policy.eu_regions_only.id
  target_id = aws_organizations_organization.this.roots[0].id
}

resource "aws_organizations_policy_attachment" "protect_controls" {
  policy_id = aws_organizations_policy.protect_controls.id
  target_id = aws_organizations_organization.this.roots[0].id
}
