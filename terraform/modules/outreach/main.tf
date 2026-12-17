# Standalone stack. Only an operator who controls the public zone can provision identities.
variable "zone_id" { type = string }
variable "root_domain" { type = string }
variable "domains" {
  type    = set(string)
  default = []
  validation {
    condition     = alltrue([for domain in var.domains : endswith(domain, ".${var.root_domain}") && can(regex("^[a-z0-9][a-z0-9-]{0,48}[a-z0-9]$", trimsuffix(domain, ".${var.root_domain}")))])
    error_message = "Only a direct, DNS-safe subdomain of the owned zone is allowed."
  }
}
variable "name" {
  type    = string
  default = "workwife-outreach"
}
data "aws_region" "current" {}
data "aws_route53_zone" "owned" {
  name         = var.root_domain
  private_zone = false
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
  domain   = each.value
  lifecycle {
    precondition {
      condition     = data.aws_route53_zone.owned.zone_id == var.zone_id
      error_message = "The selected Route 53 zone must be public and match the root domain."
    }
  }
}
resource "aws_route53_record" "verification" {
  for_each = aws_ses_domain_identity.sender
  zone_id  = var.zone_id
  name     = "_amazonses.${each.key}"
  type     = "TXT"
  ttl      = 300
  records  = [each.value.verification_token]
}
resource "aws_ses_domain_dkim" "signing" {
  for_each = aws_ses_domain_identity.sender
  domain   = each.value.domain
}
resource "aws_route53_record" "dkim" {
  for_each = { for pair in setproduct(var.domains, [0, 1, 2]) : "${pair[0]}-${pair[1]}" => pair }
  zone_id  = var.zone_id
  name     = "${aws_ses_domain_dkim.signing[each.value[0]].dkim_tokens[each.value[1]]}._domainkey.${each.value[0]}"
  type     = "CNAME"
  ttl      = 300
  records  = ["${aws_ses_domain_dkim.signing[each.value[0]].dkim_tokens[each.value[1]]}.dkim.amazonses.com"]
}
resource "aws_route53_record" "mx" {
  for_each = var.domains
  zone_id  = var.zone_id
  name     = "bounce.${each.value}"
  type     = "MX"
  ttl      = 300
  records  = ["10 feedback-smtp.${data.aws_region.current.region}.amazonses.com"]
}
resource "aws_route53_record" "spf" {
  for_each = var.domains
  zone_id  = var.zone_id
  name     = "bounce.${each.value}"
  type     = "TXT"
  ttl      = 300
  records  = ["v=spf1 include:amazonses.com -all"]
}
resource "aws_route53_record" "dmarc" {
  for_each = var.domains
  zone_id  = var.zone_id
  name     = "_dmarc.${each.value}"
  type     = "TXT"
  ttl      = 300
  records  = ["v=DMARC1; p=reject; adkim=s; aspf=r"]
}
resource "aws_ses_domain_mail_from" "sender" {
  for_each               = aws_ses_domain_identity.sender
  domain                 = each.value.domain
  mail_from_domain       = aws_route53_record.mx[each.key].name
  behavior_on_mx_failure = "RejectMessage"
  depends_on             = [aws_route53_record.spf]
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
      { Effect = "Allow", Action = ["ses:SendEmail"], Resource = concat([for i in aws_ses_domain_identity.sender : i.arn], [aws_sesv2_configuration_set.outreach.arn, aws_sesv2_contact_list.subscriptions.arn]), Condition = { StringLike = { "ses:FromAddress" = [for d in var.domains : "*@${d}"] } } }
    ]
  })
}
output "backend_environment" {
  value = {
    OUTREACH_ROOT_DOMAIN  = var.root_domain
    OUTREACH_SES_SET      = aws_sesv2_configuration_set.outreach.configuration_set_name
    OUTREACH_CONTACT_LIST = aws_sesv2_contact_list.subscriptions.contact_list_name
  }
}
