# The ML platform in one workload account: a private VPC with NO internet path
# (no internet gateway, no NAT), VPC endpoints for the AWS APIs it needs, EKS
# with a spot training pool, and KMS-encrypted buckets for data and models.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.20"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project     = "omnisent-sovereign-ml-platform"
      managed_by  = "terraform"
      data_region = var.region
    }
  }
}

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  p       = data.aws_partition.current.partition
  account = data.aws_caller_identity.current.account_id
  # eusc-de-east-1 has two AZs at launch, so the layout is built for two.
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

# ---------------------------------------------------------------------------
# Network: private subnets only. Data cannot leave over the internet because
# there is no route to it.
# ---------------------------------------------------------------------------
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = var.name
  cidr = var.vpc_cidr
  azs  = local.azs

  private_subnets = [for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 4, i)]

  create_igw         = false
  enable_nat_gateway = false

  enable_flow_log                      = true
  create_flow_log_cloudwatch_log_group = true
  create_flow_log_cloudwatch_iam_role  = true

  private_subnet_tags = { "kubernetes.io/role/internal-elb" = 1 }
}

# Private access to AWS APIs instead of a NAT gateway.
module "endpoints" {
  source  = "terraform-aws-modules/vpc/aws//modules/vpc-endpoints"
  version = "~> 6.0"

  vpc_id                     = module.vpc.vpc_id
  create_security_group      = true
  security_group_name_prefix = "${var.name}-endpoints-"
  security_group_rules = {
    https_from_vpc = {
      description = "HTTPS from inside the VPC"
      cidr_blocks = [var.vpc_cidr]
    }
  }

  endpoints = merge(
    {
      s3 = {
        service         = "s3"
        service_type    = "Gateway"
        route_table_ids = module.vpc.private_route_table_ids
      }
    },
    {
      for svc in ["ecr.api", "ecr.dkr", "sts", "ec2", "logs", "eks", "eks-auth", "kms", "elasticloadbalancing"] :
      replace(svc, ".", "_") => {
        service             = svc
        private_dns_enabled = true
        subnet_ids          = module.vpc.private_subnets
      }
    }
  )
}

# ---------------------------------------------------------------------------
# EKS: private API endpoint, encrypted secrets, audit logs, spot training pool
# ---------------------------------------------------------------------------
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = var.name
  kubernetes_version = var.kubernetes_version

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  endpoint_public_access  = false # reached over VPN / Direct Connect only
  endpoint_private_access = true

  enabled_log_types = ["api", "audit", "authenticator"]

  enable_irsa                              = true
  enable_cluster_creator_admin_permissions = true

  addons = {
    coredns    = {}
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
  }

  eks_managed_node_groups = {
    system = {
      instance_types = var.system_instance_types
      min_size       = 2
      max_size       = 4
      desired_size   = 2
      metadata_options = {
        http_tokens                 = "required"
        http_put_response_hop_limit = 1
      }
    }

    # Training runs here: spot capacity, scaled to zero when idle, tainted so
    # only training pods land on it. Checkpoints make spot interruptions cheap.
    training = {
      instance_types = var.training_instance_types
      ami_type       = var.training_ami_type
      capacity_type  = "SPOT"
      min_size       = 0
      max_size       = 4
      desired_size   = 0
      labels         = { workload = "training" }
      taints = {
        training = {
          key    = "workload"
          value  = "training"
          effect = "NO_SCHEDULE"
        }
      }
      metadata_options = {
        http_tokens                 = "required"
        http_put_response_hop_limit = 1
      }
    }
  }
}
