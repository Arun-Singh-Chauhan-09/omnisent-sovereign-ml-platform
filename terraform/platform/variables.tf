variable "region" {
  description = "eusc-de-east-1 = AWS European Sovereign Cloud. eu-central-1 works too (commercial partition)."
  type        = string
  default     = "eusc-de-east-1"

  validation {
    condition     = contains(["eusc-de-east-1", "eu-central-1", "eu-west-1", "eu-west-3", "eu-north-1", "eu-south-1", "eu-south-2"], var.region)
    error_message = "Only EU regions are allowed (London and Zurich are not in the EU)."
  }
}

variable "name" {
  type    = string
  default = "uas-ml"
}

variable "vpc_cidr" {
  type    = string
  default = "10.50.0.0/16"
}

variable "kubernetes_version" {
  description = "Check which versions are offered in your region; new partitions can lag."
  type        = string
  default     = "1.34"
}

variable "system_instance_types" {
  type    = list(string)
  default = ["m6i.large"]
}

variable "training_instance_types" {
  description = "Several types widen the spot pool. Use GPU types (e.g. g5/g6) if offered in the region."
  type        = list(string)
  default     = ["c6i.2xlarge", "c6a.2xlarge", "m6i.2xlarge"]
}

variable "training_ami_type" {
  description = "AL2023_x86_64_STANDARD for CPU; AL2023_x86_64_NVIDIA for GPU instance types."
  type        = string
  default     = "AL2023_x86_64_STANDARD"
}
