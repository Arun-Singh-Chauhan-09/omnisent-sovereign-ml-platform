output "partition" {
  value = data.aws_partition.current.partition
}

output "organization_id" {
  value = aws_organizations_organization.this.id
}

output "ou_ids" {
  value = {
    security  = aws_organizations_organizational_unit.security.id
    workloads = aws_organizations_organizational_unit.workloads.id
  }
}

output "audit_bucket" {
  value = aws_s3_bucket.audit.id
}
