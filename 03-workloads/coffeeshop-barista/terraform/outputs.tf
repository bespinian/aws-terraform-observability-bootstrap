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

output "cloudwatch_log_group" {
  description = "CloudWatch log group name"
  value       = module.lambda.lambda_cloudwatch_log_group_name
}

output "test_commands" {
  description = "Commands to test the deployment"
  value = {
    send_test_message = <<-EOT
      aws sqs send-message \
        --queue-url ${var.orders_queue_url} \
        --message-body '{"id": "order-001", "type": "latte", "size": "medium"}'
    EOT

    invoke_lambda = <<-EOT
      aws lambda invoke \
        --function-name ${module.lambda.lambda_function_name} \
        --payload '{"Records": [{"messageId": "test-1", "body": "{\"id\": \"order-001\", \"type\": \"latte\", \"size\": \"medium\"}"}]}' \
        /dev/stdout
    EOT

    tail_logs = <<-EOT
      aws logs tail ${module.lambda.lambda_cloudwatch_log_group_name} --follow
    EOT
  }
}