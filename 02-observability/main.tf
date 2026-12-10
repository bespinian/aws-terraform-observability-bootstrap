# ======================================================================================================================
# Run from the observability Account
# ======================================================================================================================

# ======================================================================================================================
# Data Sources
# ======================================================================================================================

data "aws_organizations_organization" "main" {}

data "aws_caller_identity" "current" {}

# ======================================================================================================================
# S3 Terraform State
# ======================================================================================================================

resource "aws_s3_bucket" "observability_state" {
  bucket = "observability-state-${data.aws_caller_identity.current.account_id}"
  # Enables bucket deletion without manually emptying it first.
  # Required for fully automated teardown of Terraform state infrastructure.
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "observability_state" {
  bucket = aws_s3_bucket.observability_state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "enabled" {
  bucket = aws_s3_bucket.observability_state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "default" {
  bucket = aws_s3_bucket.observability_state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ======================================================================================================================
# Observability Access Manager Sink
# ======================================================================================================================

resource "aws_oam_sink" "central" {
  name = "central-observability-sink"
}

data "aws_iam_policy_document" "sink_policy" {
  statement {
    sid       = "AllowOrganizationToLink"
    actions   = ["oam:CreateLink", "oam:UpdateLink"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    condition {
      test     = "ForAllValues:StringEquals"
      variable = "oam:ResourceTypes"
      values = [
        "AWS::CloudWatch::Metric",
        "AWS::Logs::LogGroup",
        "AWS::XRay::Trace",
        "AWS::ApplicationSignals::Service",
        "AWS::ApplicationSignals::ServiceLevelObjective"
      ]
    }

    condition {
      test     = "ForAnyValue:StringLike"
      variable = "aws:PrincipalOrgPaths"
      values   = ["${data.aws_organizations_organization.main.id}/${data.aws_organizations_organization.main.roots[0].id}/${var.workloads_ou_id}/*"]
    }
  }
}

resource "aws_oam_sink_policy" "allow_organization" {
  sink_identifier = aws_oam_sink.central.id
  policy          = data.aws_iam_policy_document.sink_policy.json
}

# ======================================================================================================================
# CloudFormation StackSet
# ======================================================================================================================

resource "aws_cloudformation_stack_set" "oam_links" {
  name             = "observability-oam-links"
  description      = "Automatically deploys OAM links and Transaction Search in all workload accounts"
  permission_model = "SERVICE_MANAGED"
  call_as          = "DELEGATED_ADMIN"

  capabilities = ["CAPABILITY_IAM"]

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  # No operation_preferences: with a failure tolerance of 0, CloudFormation
  # updates one account at a time whatever the concurrency says.

  parameters = {
    SinkIdentifier = aws_oam_sink.central.arn
    SinkAccountId  = data.aws_caller_identity.current.account_id
  }

  template_body = jsonencode({
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "OAM Link to Central Observability Account and Transaction Search"

    Parameters = {
      SinkIdentifier = {
        Type = "String"
      }
      SinkAccountId = { Type = "String" }
    }

    Conditions = {
      # Returns TRUE if the account running this stack is NOT the Sink Account
      IsNotSinkAccount = {
        "Fn::Not" = [{
          "Fn::Equals" = [
            { "Ref" = "AWS::AccountId" },
            { "Ref" = "SinkAccountId" }
          ]
        }]
      }
    }

    Resources = {
      OAMLink = {
        Type      = "AWS::Oam::Link"
        Condition = "IsNotSinkAccount"
        Properties = {
          LabelTemplate = "$AccountName"
          ResourceTypes = [
            "AWS::CloudWatch::Metric",
            "AWS::Logs::LogGroup",
            "AWS::XRay::Trace",
            "AWS::ApplicationSignals::Service",
            "AWS::ApplicationSignals::ServiceLevelObjective"
          ]
          SinkIdentifier = {
            Ref = "SinkIdentifier"
          }
        }
      }

      # Transaction Search: X-Ray stores every span in the aws/spans log
      # group, which makes all span attributes searchable.
      TransactionSearchLogsPolicy = {
        Type = "AWS::Logs::ResourcePolicy"
        Properties = {
          PolicyName = "TransactionSearchAccess"
          PolicyDocument = {
            "Fn::Sub" = jsonencode({
              Version = "2012-10-17"
              Statement = [{
                Sid       = "TransactionSearchXRayAccess"
                Effect    = "Allow"
                Principal = { Service = "xray.amazonaws.com" }
                Action    = "logs:PutLogEvents"
                Resource = [
                  "arn:$${AWS::Partition}:logs:$${AWS::Region}:$${AWS::AccountId}:log-group:aws/spans:*",
                  "arn:$${AWS::Partition}:logs:$${AWS::Region}:$${AWS::AccountId}:log-group:/aws/application-signals/data:*"
                ]
                Condition = {
                  ArnLike      = { "aws:SourceArn" = "arn:$${AWS::Partition}:xray:$${AWS::Region}:$${AWS::AccountId}:*" }
                  StringEquals = { "aws:SourceAccount" = "$${AWS::AccountId}" }
                }
              }]
            })
          }
        }
      }

      TransactionSearchConfig = {
        Type      = "AWS::XRay::TransactionSearchConfig"
        DependsOn = "TransactionSearchLogsPolicy"
        Properties = {
          IndexingPercentage = var.trace_indexing_percentage
        }
      }
    }
  })

  lifecycle {
    ignore_changes = [administration_role_arn]
  }
}

resource "aws_cloudformation_stack_set_instance" "workloads_ou" {
  stack_set_name            = aws_cloudformation_stack_set.oam_links.name
  call_as                   = "DELEGATED_ADMIN"
  stack_set_instance_region = var.region

  deployment_targets {
    organizational_unit_ids = [var.workloads_ou_id]
  }

  # Left as deployed in part 1. With a failure tolerance of 0 the accounts
  # are still updated one at a time, and the provider cannot change this
  # block in place for an OU target (it sends the OU ID as an account ID).
  operation_preferences {
    max_concurrent_count    = 10
    failure_tolerance_count = 0
    region_concurrency_type = "PARALLEL"
  }

  depends_on = [aws_oam_sink_policy.allow_organization]
}

# ======================================================================================================================
# Transaction Search in the observability account
# ======================================================================================================================
# The StackSet enables it in every workload account. The monitoring account
# needs it too, to search spans across accounts.

data "aws_partition" "current" {}

data "aws_iam_policy_document" "transaction_search" {
  statement {
    sid     = "TransactionSearchXRayAccess"
    actions = ["logs:PutLogEvents"]
    resources = [
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:aws/spans:*",
      "arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/application-signals/data:*",
    ]

    principals {
      type        = "Service"
      identifiers = ["xray.amazonaws.com"]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:xray:${var.region}:${data.aws_caller_identity.current.account_id}:*"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "transaction_search" {
  policy_name     = "TransactionSearchAccess"
  policy_document = data.aws_iam_policy_document.transaction_search.json
}

resource "aws_xray_trace_segment_destination" "cloudwatch_logs" {
  destination = "CloudWatchLogs"

  depends_on = [aws_cloudwatch_log_resource_policy.transaction_search]
}

resource "aws_xray_indexing_rule" "default" {
  name = "Default"

  rule {
    probabilistic {
      desired_sampling_percentage = var.trace_indexing_percentage
    }
  }

  depends_on = [aws_xray_trace_segment_destination.cloudwatch_logs]
}
