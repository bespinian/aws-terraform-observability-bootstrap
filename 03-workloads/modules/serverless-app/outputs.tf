output "tf_state_bucket_name" {
  description = "The name of the S3 bucket created to store Terraform state. Set it as the bucket in backend_override.tf."
  value       = aws_s3_bucket.state.id
}