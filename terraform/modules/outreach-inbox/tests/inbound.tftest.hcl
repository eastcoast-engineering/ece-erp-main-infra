mock_provider "aws" {
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
  mock_data "aws_caller_identity" { defaults = { account_id = "123456789012" } }
}
run "private_storage" {
  command = plan
  assert {
    condition     = length(aws_ses_receipt_rule.reply) == 0 && length(aws_route53_record.inbound) == 0 && aws_s3_bucket_public_access_block.mail.block_public_policy && aws_sqs_queue.events.sqs_managed_sse_enabled && !aws_s3_bucket.mail.force_destroy
    error_message = "Sandbox storage cannot publish MX records, activate public mail or discard stored objects."
  }
}
run "inbound" {
  command = plan
  variables {
    receiving    = { domain = "replies.example.test", zone_id = "Z0123456789", rule_set = "existing" }
    backend_role = "qa"
  }
  assert {
    condition     = aws_ses_receipt_rule.reply[0].scan_enabled && aws_ses_receipt_rule.reply[0].tls_policy == "Require" && length(aws_route53_record.inbound) == 1 && length(aws_iam_role_policy.consumer) == 1 && output.backend_environment.OUTREACH_REPLY_TO == "campaign@replies.example.test"
    error_message = "Receiving must use a dedicated mailbox, scanning, TLS and a scoped consumer."
  }
}
run "reject_apex" {
  command = plan
  variables { receiving = { domain = "example.test", zone_id = "Z0123456789", rule_set = "existing" } }
  expect_failures = [var.receiving]
}

run "external_reply_dns" {
  command = plan
  variables { receiving = { domain = "replies.example.pp.ua", external_zone = "example.pp.ua", rule_set = "existing" } }
  assert {
    condition     = length(aws_route53_record.inbound) == 0 && length(aws_route53_record.identity) == 0 && length(aws_ses_receipt_rule.reply) == 1 && output.external_dns_records[1].value == "inbound-smtp.us-east-1.amazonaws.com" && output.external_dns_records[1].name == "replies.example.pp.ua" && output.external_dns_records[0].name == "_amazonses.replies.example.pp.ua"
    error_message = "External DNS needs the exact regional reply MX and TXT without any Route 53 changes."
  }
}
run "reject_wrong_reply_zone" {
  command = plan
  variables { receiving = { domain = "replies.example.pp.ua", external_zone = "other.pp.ua", rule_set = "existing" } }
  expect_failures = [var.receiving]
}
