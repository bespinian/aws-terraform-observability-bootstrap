terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.28"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  function_name = "${var.service_name}-${var.environment}"
  queue_name    = "${var.service_name}-queue-${var.environment}"
  dlq_name      = "${var.service_name}-queue-dlq-${var.environment}"

  # ADOT Lambda layer for OpenTelemetry (Python, x86_64)
  # https://aws-otel.github.io/docs/getting-started/lambda/lambda-python
  adot_layer_arn = "arn:aws:lambda:${data.aws_region.current.region}:901920570463:layer:aws-otel-python-amd64-ver-1-29-0:1"
}

# ======================================================================================================================
# S3 Terraform State Bucket
# ======================================================================================================================

resource "aws_s3_bucket" "state" {
  bucket        = "terraform-state-${var.service_name}-${var.environment}-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

# SSE-S3 (AES256) is enough for demo state; a customer managed key would
# add a KMS key and its policy to every workload account.
# trivy:ignore:AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ======================================================================================================================
# SQS Queue (Orders Queue - consumed by barista service)
# ======================================================================================================================

resource "aws_sqs_queue" "dlq" {
  name                      = local.dlq_name
  message_retention_seconds = 1209600 # 14 days
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "orders" {
  name                       = local.queue_name
  visibility_timeout_seconds = var.sqs_visibility_timeout
  message_retention_seconds  = var.sqs_message_retention
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 3
  })
}

# The queue is consumed from another account, which SQS only permits when the
# queue's resource policy allows it. We grant the consumer account rather than
# the barista role: that role does not exist yet when this service deploys, and
# SQS rejects a policy naming an unknown principal. The role's own IAM policy
# in the consumer account still decides which role may read.
data "aws_iam_policy_document" "orders_consumers" {
  count = length(var.consumer_account_ids) > 0 ? 1 : 0

  statement {
    sid    = "AllowCrossAccountConsume"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
    ]
    resources = [aws_sqs_queue.orders.arn]

    principals {
      type        = "AWS"
      identifiers = [for id in var.consumer_account_ids : "arn:aws:iam::${id}:root"]
    }
  }
}

resource "aws_sqs_queue_policy" "orders_consumers" {
  count = length(var.consumer_account_ids) > 0 ? 1 : 0

  queue_url = aws_sqs_queue.orders.url
  policy    = data.aws_iam_policy_document.orders_consumers[0].json
}

# ======================================================================================================================
# Lambda Function
# ======================================================================================================================

module "lambda" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "~> 7.0"

  function_name = local.function_name
  handler       = "coffeeshop_order.handler.lambda_handler"
  runtime       = "python3.13"
  memory_size   = var.lambda_memory_size
  timeout       = var.lambda_timeout

  create_package         = false
  local_existing_package = "${path.module}/../lambda-deployment.zip"

  layers = [local.adot_layer_arn]

  environment_variables = {
    # APP configuration
    SERVICE_NAME    = var.service_name
    ENV             = var.environment
    ORDER_QUEUE_URL = aws_sqs_queue.orders.url

    # ADOT configuration
    OPENTELEMETRY_COLLECTOR_CONFIG_FILE = "/var/task/coffeeshop_order/adot/collector-config.yaml"
    AWS_LAMBDA_EXEC_WRAPPER             = "/opt/otel-instrument"

    # OTEL configuration
    OTEL_RESOURCE_ATTRIBUTES    = "aws.log.group.names=/aws/lambda/${local.function_name}"
    OTEL_PYTHON_LOG_CORRELATION = true
    # Write the W3C traceparent/baggage headers and the X-Ray header onto
    # outgoing SQS messages, so coffeeshop-barista can continue this trace.
    OTEL_PROPAGATORS = "tracecontext,baggage,xray"
  }

  tracing_mode = var.enable_xray_tracing ? "Active" : null

  cloudwatch_logs_retention_in_days = 14

  attach_tracing_policy = var.enable_xray_tracing

  attach_policy_statements = true
  policy_statements = {
    sqs_send = {
      effect = "Allow"
      actions = [
        "sqs:SendMessage",
        "sqs:GetQueueAttributes",
      ]
      resources = [aws_sqs_queue.orders.arn]
    }
    xray = {
      effect = "Allow"
      actions = [
        "xray:PutTraceSegments",
        "xray:PutTelemetryRecords",
      ]
      resources = ["*"]
    }
    cloudwatch_logs = {
      effect = "Allow"
      actions = [
        "logs:CreateLogGroup",
        "logs:CreateLogStream",
        "logs:PutLogEvents",
      ]
      resources = ["*"]
    }
    cloudwatch_metrics = {
      effect = "Allow"
      actions = [
        "cloudwatch:PutMetricData",
      ]
      resources = ["*"]
    }
  }
}