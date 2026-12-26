variable "enable_rql" {
  description = "Run private RQL alongside Main after the five reader URLs and gRPC token have been provisioned in SSM."
  type        = bool
  default     = false
}

locals {
  rql_address = { name = "RQL_GRPC_ADDRESS", value = "127.0.0.1:50156" }
  rql_parameters = {
    for key in ["RQL_MAIN_DATABASE_URL", "RQL_AI_DATABASE_URL", "RQL_ADMIN_DATABASE_URL", "RQL_LEAD_DATABASE_URL", "RQL_DOMAIN_DATABASE_URL", "RQL_GRPC_TOKEN"] :
    key => "arn:${data.aws_partition.current.partition}:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/${local.project_slug}/${local.environment_slug}/rql/${lower(key)}"
  }
  # Only the execution role resolves these SecureStrings. The API gets the
  # transport secret and address. RQL never inherits the API environment.
  rql_containers = var.enable_rql ? [
    merge({
      name        = "workwife-rql"
      image       = "${aws_ecr_repository.api.repository_url}:bootstrap"
      command     = ["/usr/local/bin/workwife-rql"]
      essential   = true
      environment = [local.rql_address]
      secrets     = [for name, arn in local.rql_parameters : { name = name, valueFrom = arn }]
      }, var.enable_cloudwatch_logs ? {
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.api.name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "rql"
        }
      }
    } : {})
  ] : []
}

variable "rql_reader_manifest_sha256" {
  description = "Opt in to reader bootstrap on a private runner using this reviewed reader_columns file digest. Null for externally managed roles."
  type        = string
  default     = null
  validation {
    condition     = var.rql_reader_manifest_sha256 == null || can(regex("^[a-f0-9]{64}$", var.rql_reader_manifest_sha256))
    error_message = "Use the reviewed 64-character SHA-256 digest."
  }
}

# This optional provisioner runs on a private database administration runner.
# Neither the database URLs nor passwords enter Terraform inputs or state.
resource "terraform_data" "rql_readers" {
  count            = var.rql_reader_manifest_sha256 == null ? 0 : 1
  triggers_replace = [var.rql_reader_manifest_sha256, filesha256("${path.module}/rql_readers.py")]

  provisioner "local-exec" {
    command = "python3 -B \"${path.module}/rql_readers.py\""
    environment = {
      RQL_MANIFEST_SHA256 = var.rql_reader_manifest_sha256
      RQL_ENVIRONMENT     = var.environment
    }
  }
}
