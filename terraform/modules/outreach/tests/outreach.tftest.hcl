mock_provider "aws" {
  mock_data "aws_route53_zone" {
    defaults = { zone_id = "Z012345678912" }
  }
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
}
variables {
  zone_id      = "Z012345678912"
  root_domain  = "example.test"
  domains      = ["news.example.test", "events.example.test"]
  backend_role = "qa"
}
run "two_owned_domains" {
  command = plan
  assert {
    condition     = length(aws_route53_record.dkim) == 6 && length(aws_route53_record.dmarc) == 2 && length(aws_route53_record.spf) == 2 && length(aws_route53_record.mx) == 2 && length(aws_iam_role_policy.outreach) == 1 && alltrue([for d in aws_ses_domain_mail_from.sender : d.behavior_on_mx_failure == "RejectMessage"]) && length(aws_sesv2_configuration_set.outreach.suppression_options[0].suppressed_reasons) == 2
    error_message = "Each identity must be authenticated and reject an unverified MAIL FROM."
  }
}
run "reject_other_zones" {
  command = plan
  variables { domains = ["someone-else.test"] }
  expect_failures = [var.domains]
}
