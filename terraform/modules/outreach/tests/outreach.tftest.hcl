mock_provider "cloudflare" {}
mock_provider "aws" {
  mock_data "aws_region" { defaults = { region = "us-east-1" } }
}
variables {
  domains = {
    "example.com"   = { zone_id = "0123456789abcdef0123456789abcdef", organisation_id = "12345678-0000-4000-b000-000000000001" }
    "example.co.uk" = { zone_id = "0123456789abcdef0123456789abcde0", organisation_id = "12345678-0000-4000-b000-000000000002" }
  }
  backend_role = "qa"
}
override_data {
  target = data.cloudflare_zone.owned["example.com"]
  values = { name = "example.com", status = "active" }
}
override_data {
  target = data.cloudflare_zone.owned["example.co.uk"]
  values = { name = "example.co.uk", status = "active" }
}
run "two_owned_domains" {
  command = plan
  assert {
    condition     = length(cloudflare_dns_record.dkim) == 6 && alltrue([for record in cloudflare_dns_record.dkim : record.proxied == false]) && length(cloudflare_dns_record.verification) == 2 && cloudflare_dns_record.mx["example.com"].priority == 10 && strcontains(output.backend_environment.OUTREACH_OWNED_DOMAINS, "12345678-0000-4000-b000-000000000002=example.co.uk") && length(cloudflare_dns_record.dmarc) == 2 && length(cloudflare_dns_record.spf) == 2 && length(cloudflare_dns_record.mx) == 2 && length(aws_iam_role_policy.outreach) == 1 && alltrue([for d in aws_ses_domain_mail_from.sender : d.behavior_on_mx_failure == "RejectMessage"]) && length(aws_sesv2_configuration_set.outreach.suppression_options[0].suppressed_reasons) == 2
    error_message = "Each identity must be authenticated and reject an unverified MAIL FROM."
  }
}
run "reject_other_zones" {
  command = plan
  override_data {
    target = data.cloudflare_zone.owned["example.com"]
    values = { name = "other.com", status = "active" }
  }
  expect_failures = [aws_ses_domain_identity.sender["example.com"]]
}
run "reject_pending_zone" {
  command = plan
  override_data {
    target = data.cloudflare_zone.owned["example.com"]
    values = { name = "example.com", status = "pending" }
  }
  expect_failures = [aws_ses_domain_identity.sender["example.com"]]
}

run "external_dns" {
  command = plan
  variables { domains = { "example.pp.ua" = { external_zone = "example.pp.ua", organisation_id = "12345678-0000-4000-b000-000000000001" } } }
  assert {
    condition     = length(data.cloudflare_zone.owned) == 0 && length(cloudflare_dns_record.mx) == 0 && length(cloudflare_dns_record.dkim) == 0 && length(output.external_dns_records["example.pp.ua"]) == 7 && aws_ses_domain_mail_from.sender["example.pp.ua"].mail_from_domain == "bounce.example.pp.ua"
    error_message = "Externally managed domains need seven records and no DNS writes."
  }
}
run "reject_wrong_external_zone" {
  command = plan
  variables { domains = { "example.pp.ua" = { external_zone = "wrong.pp.ua", organisation_id = "12345678-0000-4000-b000-000000000001" } } }
  expect_failures = [var.domains]
}
