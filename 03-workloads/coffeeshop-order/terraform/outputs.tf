output "tf_state_bucket_name" {
  description = "S3 bucket name for Terraform state"
  value       = aws_s3_bucket.state.bucket
}

output "lambda_function_name" {
  description = "Name of the Lambda function"
  value       = module.lambda.lambda_function_name
}

output "lambda_function_arn" {
  description = "ARN of the Lambda function"
  value       = module.lambda.lambda_function_arn
}

output "lambda_function_url" {
  description = "Lambda function invoke ARN (for API Gateway integration)"
  value       = module.lambda.lambda_function_invoke_arn
}

output "cloudwatch_log_group" {
  description = "CloudWatch log group name"
  value       = module.lambda.lambda_cloudwatch_log_group_name
}

# Queue outputs (for barista service to consume)
output "orders_queue_url" {
  description = "URL of the orders SQS queue (for barista service)"
  value       = aws_sqs_queue.orders.url
}

output "orders_queue_arn" {
  description = "ARN of the orders SQS queue (for barista service IAM)"
  value       = aws_sqs_queue.orders.arn
}

output "orders_dlq_url" {
  description = "URL of the orders dead-letter queue"
  value       = aws_sqs_queue.dlq.url
}

output "test_commands" {
  description = "Commands to test the deployment"
  value = {
    invoke_lambda = <<-EOT
      aws lambda invoke \
        --function-name ${module.lambda.lambda_function_name} \
        --payload '{"type": "latte", "size": "medium"}' \
        /dev/stdout
    EOT

    tail_logs = <<-EOT
      aws logs tail ${module.lambda.lambda_cloudwatch_log_group_name} --follow
    EOT

    check_queue = <<-EOT
      aws sqs get-queue-attributes \
        --queue-url ${aws_sqs_queue.orders.url} \
        --attribute-names ApproximateNumberOfMessages
    EOT
  }
}