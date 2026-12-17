# Each zone must already be active and approved for the named organisation.
variable "domains" {
  type    = map(object({ zone_id = optional(string), external_zone = optional(string), organisation_id = string }))
  default = {}
  validation {
    condition = alltrue([for name, binding in var.domains :
      length(name) <= 253 && can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]{2,63}$", name)) &&
      (binding.external_zone == null ? can(regex("^[0-9a-f]{32}$", binding.zone_id)) : binding.zone_id == null && binding.external_zone == name) &&
      can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", binding.organisation_id))
    ])
    error_message = "Each approved domain needs a Cloudflare zone ID or an exact externally managed zone name, plus an organisation UUID."
  }
}
variable "name" {
  type    = string
  default = "workwife-outreach"
}
data "aws_region" "current" {}
locals {
  managed  = { for name, binding in var.domains : name => binding if binding.external_zone == null }
  external = { for name, binding in var.domains : name => binding if binding.external_zone != null }
  spf      = "v=spf1 include:amazonses.com -all"
  dmarc    = "v=DMARC1; p=reject; adkim=s; aspf=r"
  feedback = "feedback-smtp.${data.aws_region.current.region}.amazonses.com"
}
data "cloudflare_zone" "owned" {
  for_each = local.managed
  zone_id  = each.value.zone_id
}
resource "aws_sesv2_contact_list" "subscriptions" {
  contact_list_name = var.name
  description       = "Permission-based outreach. Retain opt-outs across sending identities."
  lifecycle { prevent_destroy = true }
}
resource "aws_sesv2_configuration_set" "outreach" {
  configuration_set_name = var.name
  suppression_options { suppressed_reasons = ["BOUNCE", "COMPLAINT"] }
  reputation_options { reputation_metrics_enabled = true }
  delivery_options { tls_policy = "REQUIRE" }
}
resource "aws_ses_domain_identity" "sender" {
  for_each = var.domains
  domain   = each.key
  lifecycle {
    precondition {
      condition     = each.value.external_zone != null ? each.value.external_zone == each.key : data.cloudflare_zone.owned[each.key].name == each.key && data.cloudflare_zone.owned[each.key].status == "active"
      error_message = "The Cloudflare zone must be active and match this exact domain."
    }
  }
}
resource "cloudflare_dns_record" "verification" {
  for_each = local.managed
  zone_id  = var.domains[each.key].zone_id
  name     = "_amazonses.${each.key}"
  type     = "TXT"
  ttl      = 300
  content  = jsonencode(aws_ses_domain_identity.sender[each.key].verification_token)
}
resource "aws_ses_domain_dkim" "signing" {
  for_each = aws_ses_domain_identity.sender
  domain   = each.value.domain
}
resource "cloudflare_dns_record" "dkim" {
  for_each = { for pair in setproduct(keys(local.managed), [0, 1, 2]) : "${pair[0]}-${pair[1]}" => pair }
  zone_id  = var.domains[each.value[0]].zone_id
  proxied  = false
  name     = "${aws_ses_domain_dkim.signing[each.value[0]].dkim_tokens[each.value[1]]}._domainkey.${each.value[0]}"
  type     = "CNAME"
  ttl      = 300
  content  = "${aws_ses_domain_dkim.signing[each.value[0]].dkim_tokens[each.value[1]]}.dkim.amazonses.com"
}
resource "cloudflare_dns_record" "mx" {
  for_each = local.managed
  zone_id  = var.domains[each.key].zone_id
  name     = "bounce.${each.key}"
  type     = "MX"
  ttl      = 300
  priority = 10
  content  = local.feedback
}
resource "cloudflare_dns_record" "spf" {
  for_each = local.managed
  zone_id  = var.domains[each.key].zone_id
  name     = "bounce.${each.key}"
  type     = "TXT"
  ttl      = 300
  content  = jsonencode(local.spf)
}
resource "cloudflare_dns_record" "dmarc" {
  for_each = local.managed
  zone_id  = var.domains[each.key].zone_id
  name     = "_dmarc.${each.key}"
  type     = "TXT"
  ttl      = 300
  content  = jsonencode(local.dmarc)
}
resource "aws_ses_domain_mail_from" "sender" {
  for_each               = aws_ses_domain_identity.sender
  domain                 = each.value.domain
  mail_from_domain       = var.domains[each.key].external_zone == null ? cloudflare_dns_record.mx[each.key].name : "bounce.${each.key}"
  behavior_on_mx_failure = "RejectMessage"
  depends_on             = [cloudflare_dns_record.spf]
}
variable "backend_role" {
  type    = string
  default = null
}
resource "aws_iam_role_policy" "outreach" {
  count = var.backend_role != null && length(var.domains) > 0 ? 1 : 0
  name  = var.name
  role  = var.backend_role
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ses:GetEmailIdentity"], Resource = [for i in aws_ses_domain_identity.sender : i.arn] },
      { Effect = "Allow", Action = ["ses:SendEmail"], Resource = concat([for i in aws_ses_domain_identity.sender : i.arn], [aws_sesv2_configuration_set.outreach.arn, aws_sesv2_contact_list.subscriptions.arn]), Condition = { StringLike = { "ses:FromAddress" = [for d in keys(var.domains) : "*@${d}"] } } }
    ]
  })
}
output "backend_environment" {
  value = {
    OUTREACH_OWNED_DOMAINS = join(",", [for domain, value in var.domains : "${value.organisation_id}=${domain}"])
    OUTREACH_SES_SET       = aws_sesv2_configuration_set.outreach.configuration_set_name
    OUTREACH_CONTACT_LIST  = aws_sesv2_contact_list.subscriptions.contact_list_name
  }
}

# Operator-only output. No DNS credentials or provider calls are required in the campaign app.
output "external_dns_records" {
  value = { for name, binding in local.external : name => concat([
    { type = "TXT", name = "_amazonses.${name}", value = aws_ses_domain_identity.sender[name].verification_token },
    { type = "MX", name = "bounce.${name}", value = local.feedback, priority = 10 },
    { type = "TXT", name = "bounce.${name}", value = local.spf },
    { type = "TXT", name = "_dmarc.${name}", value = local.dmarc }
    ], [for i in range(3) : {
      type  = "CNAME"
      name  = "${aws_ses_domain_dkim.signing[name].dkim_tokens[i]}._domainkey.${name}"
      value = "${aws_ses_domain_dkim.signing[name].dkim_tokens[i]}.dkim.amazonses.com"
  }]) }
}
