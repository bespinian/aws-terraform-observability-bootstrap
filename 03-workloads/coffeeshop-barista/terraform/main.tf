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
# Lambda Function (consumes from orders queue)
# ======================================================================================================================

module "lambda" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "~> 7.0"

  function_name = local.function_name
  handler       = "coffeeshop_barista.handler.lambda_handler"
  runtime       = "python3.13"
  memory_size   = var.lambda_memory_size
  timeout       = var.lambda_timeout

  create_package         = false
  local_existing_package = "${path.module}/../lambda-deployment.zip"

  layers = [local.adot_layer_arn]

  environment_variables = {
    # APP configuration
    SERVICE_NAME = var.service_name
    ENV          = var.environment

    # ADOT configuration
    OPENTELEMETRY_COLLECTOR_CONFIG_FILE = "/var/task/coffeeshop_barista/adot/collector-config.yaml"
    AWS_LAMBDA_EXEC_WRAPPER             = "/opt/otel-instrument"

    # OTEL configuration
    OTEL_RESOURCE_ATTRIBUTES    = "aws.log.group.names=/aws/lambda/${local.function_name}"
    OTEL_PYTHON_LOG_CORRELATION = true
    # Read every header coffeeshop-order wrote onto the message (W3C
    # traceparent/baggage plus the X-Ray header), so the message span joins
    # the producer's trace.
    OTEL_PROPAGATORS = "tracecontext,baggage,xray"
  }

  tracing_mode = var.enable_xray_tracing ? "Active" : null

  cloudwatch_logs_retention_in_days = 14

  attach_tracing_policy = var.enable_xray_tracing

  # SQS trigger from orders queue (owned by coffeeshop-order)
  event_source_mapping = {
    sqs = {
      event_source_arn                   = var.orders_queue_arn
      batch_size                         = 10
      maximum_batching_window_in_seconds = 5
      function_response_types            = ["ReportBatchItemFailures"]
    }
  }

  allowed_triggers = {
    sqs = {
      principal  = "sqs.amazonaws.com"
      source_arn = var.orders_queue_arn
    }
  }

  # Permission to consume from orders queue
  attach_policy_statements = true
  policy_statements = {
    sqs = {
      effect = "Allow"
      actions = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:GetQueueAttributes",
      ]
      resources = [var.orders_queue_arn]
    }
    xray = {
      effect = "Allow"
      actions = [
        "xray:PutTraceSegments",
        "xray:PutTelemetryRecords",
      ]
      resources = ["*"]
    }
    # The collector's awsemf exporter writes metrics as EMF log events into
    # its own log group, outside the function's /aws/lambda/* group that the
    # module's default logs policy covers.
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
