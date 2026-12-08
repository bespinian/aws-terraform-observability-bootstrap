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
  adot_layer_arn = "arn:aws:lambda:${data.aws_region.current.region}:615299751070:layer:AWSOpenTelemetryDistroPython:33"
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

    AWS_LAMBDA_EXEC_WRAPPER = "/opt/otel-instrument"

    # Trace every invocation
    OTEL_TRACES_SAMPLER = "always_on"

    # Custom metrics: OTLP to the CloudWatch metrics endpoint, and EMF to the
    # function's log group (classic CloudWatch metrics in this namespace)
    OTEL_METRICS_EXPORTER               = "otlp,awsemf"
    OTEL_EXPORTER_OTLP_METRICS_ENDPOINT = "https://monitoring.${data.aws_region.current.region}.amazonaws.com/v1/metrics"
    OTEL_EXPORTER_OTLP_LOGS_HEADERS     = "x-aws-metric-namespace=${local.function_name}"

    # Application logs as JSON records that carry traceId and spanId
    OTEL_LOGS_EXPORTER                               = "console"
    OTEL_PYTHON_LOGGING_AUTO_INSTRUMENTATION_ENABLED = "true"
  }

  tracing_mode = var.enable_xray_tracing ? "Active" : null

  cloudwatch_logs_retention_in_days = 14
  logging_log_format                = "JSON"
  logging_application_log_level     = "INFO"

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

  # Permission to consume from orders queue
  attach_policy = true
  policy        = "arn:aws:iam::aws:policy/CloudWatchLambdaApplicationSignalsExecutionRolePolicy"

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
