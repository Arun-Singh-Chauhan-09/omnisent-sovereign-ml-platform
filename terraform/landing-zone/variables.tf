variable "region" {
  description = "Home region. eusc-de-east-1 = AWS European Sovereign Cloud (Brandenburg)."
  type        = string
  default     = "eusc-de-east-1"

  validation {
    condition     = contains(var.allowed_regions, var.region)
    error_message = "region must be one of allowed_regions."
  }
}

variable "allowed_regions" {
  description = <<-EOT
    Regions member accounts may use. EU member states only: London (eu-west-2)
    and Zurich (eu-central-2) are in Europe but not in the EU, so they are
    deliberately absent. In the aws-eusc partition only eusc-de-east-1 exists.
  EOT
  type        = list(string)
  default     = ["eusc-de-east-1", "eu-central-1"]

  validation {
    condition = alltrue([
      for r in var.allowed_regions :
      contains(["eusc-de-east-1", "eu-central-1", "eu-west-1", "eu-west-3", "eu-north-1", "eu-south-1", "eu-south-2"], r)
    ])
    error_message = "allowed_regions may only contain EU regions."
  }
}

variable "platform_admin_role_name" {
  description = "Role (in every account) allowed to change protected controls — used by the pipeline and break-glass only."
  type        = string
  default     = "platform-admin"
}

variable "accounts" {
  description = "Member accounts to create, e.g. { training = { email = \"aws+training@example.com\", ou = \"workloads\" } }"
  type = map(object({
    email = string
    ou    = string
  }))
  default = {}

  validation {
    condition     = alltrue([for a in values(var.accounts) : contains(["security", "workloads"], a.ou)])
    error_message = "ou must be security or workloads."
  }
}
