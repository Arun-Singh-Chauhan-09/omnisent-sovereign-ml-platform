output "partition" {
  value = data.aws_partition.current.partition
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "training_role_arn" {
  value = aws_iam_role.training.arn
}

output "serving_role_arn" {
  value = aws_iam_role.serving.arn
}

output "models_bucket" {
  value = aws_s3_bucket.this["models"].id
}

output "training_data_bucket" {
  value = aws_s3_bucket.this["training_data"].id
}

output "ecr_repository_url" {
  value = aws_ecr_repository.ml.repository_url
}
