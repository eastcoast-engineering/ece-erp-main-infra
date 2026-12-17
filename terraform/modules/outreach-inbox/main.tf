# Use a dedicated receiving subdomain. Never replace an account's active SES rule set.
variable "name" {
  type    = string
  default = "workwife-outreach-inbox"
}
variable "backend_role" {
  type    = string
  default = null
}
variable "receiving" {
  type = object({
    domain        = string
    zone_id       = optional(string)
    external_zone = optional(string)
    rule_set      = string
  })
  default = null
  validation {
    condition = var.receiving == null ? true : can(regex("^replies[.][a-z0-9.-]+[.][a-z]+$", var.receiving.domain)) && length(var.receiving.rule_set) > 0 && (
      var.receiving.external_zone == null ? try(length(var.receiving.zone_id) > 0, false) :
      var.receiving.zone_id == null && var.receiving.domain == "replies.${var.receiving.external_zone}"
    )
    error_message = "Use replies.<owned domain> and an explicitly selected SES rule set."
  }
}
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
locals {
  account  = data.aws_caller_identity.current.account_id
  region   = data.aws_region.current.region
  bucket   = "${var.name}-${local.account}-${local.region}"
  enabled  = var.receiving != null
  external = try(var.receiving.external_zone != null, false)
  inbound  = "inbound-smtp.${local.region}.amazonaws.com"
}
resource "aws_s3_bucket" "mail" {
  bucket        = local.bucket
  force_destroy = false
}
resource "aws_s3_bucket_public_access_block" "mail" {
  bucket                  = aws_s3_bucket.mail.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "mail" {
  bucket = aws_s3_bucket.mail.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}
resource "aws_s3_bucket_lifecycle_configuration" "mail" {
  bucket = aws_s3_bucket.mail.id
  rule {
    id     = "expire-raw-mail"
    status = "Enabled"
    filter { prefix = "replies/" }
    expiration { days = 30 }
  }
}
resource "aws_sqs_queue" "dead" {
  name                      = "${var.name}-dead"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}
resource "aws_sqs_queue" "events" {
  name                       = var.name
  visibility_timeout_seconds = 180
  message_retention_seconds  = 345600
  sqs_managed_sse_enabled    = true
  redrive_policy             = jsonencode({ deadLetterTargetArn = aws_sqs_queue.dead.arn, maxReceiveCount = 5 })
}
resource "aws_sqs_queue_policy" "from_s3" {
  queue_url = aws_sqs_queue.events.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow", Principal = { Service = "s3.amazonaws.com" }, Action = "sqs:SendMessage", Resource = aws_sqs_queue.events.arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_s3_bucket.mail.arn }, StringEquals = { "aws:SourceAccount" = local.account } }
    }]
  })
}
resource "aws_s3_bucket_notification" "replies" {
  bucket = aws_s3_bucket.mail.id
  queue {
    queue_arn     = aws_sqs_queue.events.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "replies/"
  }
  depends_on = [aws_sqs_queue_policy.from_s3]
}
resource "aws_iam_role_policy" "consumer" {
  count = var.backend_role == null ? 0 : 1
  role  = var.backend_role
  name  = var.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = "${aws_s3_bucket.mail.arn}/replies/*" },
      { Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage"], Resource = aws_sqs_queue.events.arn }
    ]
  })
}
resource "aws_s3_bucket_policy" "from_ses" {
  count  = local.enabled ? 1 : 0
  bucket = aws_s3_bucket.mail.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow", Principal = { Service = "ses.amazonaws.com" }, Action = "s3:PutObject", Resource = "${aws_s3_bucket.mail.arn}/replies/*",
      Condition = { StringEquals = { "AWS:SourceAccount" = local.account, "AWS:SourceArn" = "arn:aws:ses:${local.region}:${local.account}:receipt-rule-set/${var.receiving.rule_set}:receipt-rule/${var.name}" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.mail]
}
resource "aws_ses_domain_identity" "reply" {
  count  = local.enabled ? 1 : 0
  domain = var.receiving.domain
}
resource "aws_route53_record" "identity" {
  count   = local.enabled && !local.external ? 1 : 0
  zone_id = var.receiving.zone_id
  name    = "_amazonses.${var.receiving.domain}"
  type    = "TXT"
  ttl     = 300
  records = [aws_ses_domain_identity.reply[0].verification_token]
}
resource "aws_ses_receipt_rule" "reply" {
  count         = local.enabled ? 1 : 0
  name          = var.name
  rule_set_name = var.receiving.rule_set
  recipients    = [var.receiving.domain]
  enabled       = true
  scan_enabled  = true
  tls_policy    = "Require"
  s3_action {
    bucket_name       = aws_s3_bucket.mail.id
    object_key_prefix = "replies/"
    position          = 1
  }
  depends_on = [aws_s3_bucket_policy.from_ses, aws_s3_bucket_notification.replies, aws_route53_record.identity]
}
resource "aws_route53_record" "inbound" {
  count      = local.enabled && !local.external ? 1 : 0
  zone_id    = var.receiving.zone_id
  name       = var.receiving.domain
  type       = "MX"
  ttl        = 300
  records    = ["10 ${local.inbound}"]
  depends_on = [aws_ses_receipt_rule.reply]
}
output "backend_environment" {
  value = {
    OUTREACH_INBOUND_BUCKET    = aws_s3_bucket.mail.id
    OUTREACH_INBOUND_QUEUE_URL = aws_sqs_queue.events.url
    OUTREACH_REPLY_TO          = local.enabled ? "campaign@${var.receiving.domain}" : ""
  }
}

output "external_dns_records" {
  value = local.external ? [
    { type = "TXT", name = "_amazonses.${var.receiving.domain}", value = aws_ses_domain_identity.reply[0].verification_token },
    { type = "MX", name = var.receiving.domain, value = local.inbound, priority = 10 }
  ] : []
}
