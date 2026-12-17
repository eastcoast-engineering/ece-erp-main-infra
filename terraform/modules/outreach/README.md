# Full campaign domains with Cloudflare DNS and Amazon SES

This opt-in stack runs independently of transactional mail and uses a separate Terraform state. Use one authoritative domain set per SES region and account. Confirm the account's contact list allowance before rollout. Retain the list and opt-outs across identity changes. An address is a sending alias, with replies routed to an operator-controlled inbox. SES does not create login mailboxes.

In Email Cold Calling open Campaigns, select a campaign and go to Domains. Open a domain and choose DNS records. Confirm control of the registered domain and delegation to Cloudflare. Supply the zone ID and export a request. Review both the organisation and domain against the account before merging into the full deployment map. Never replace another organisation's entries. Each domain must match its active zone exactly.

Example input for a reviewed deployment, with placeholder identifiers

```hcl
domains = {
  "example.com" = {
    zone_id         = "0123456789abcdef0123456789abcdef"
    organisation_id = "12345678-0000-4000-b000-000000000001"
  }
}
```

Provide CLOUDFLARE_API_TOKEN to the Terraform runner only with Zone Read and DNS Edit for approved zones. Keep the separate Registrar credential out of Terraform. Review existing records and import conflicting resources intentionally. The stack creates SES authentication records only. The bounce MX is for MAIL FROM, never an inbox. Keep transactional and pre-existing Route 53 states separate. Plan any migration of legacy identities independently before changing a deployed state.

Set backend_role to the ECS task role and use the same AWS region as the task. Run terraform init, validate and plan against the dedicated state. Apply only after operator approval. Transfer backend_environment outputs into the task along with OUTREACH_TEST_INBOX and OUTREACH_REPLY_TO. Verify control of both inboxes. For inbound processing use the separate [outreach inbox](../outreach-inbox/README.md) stack or a dedicated plus-addressable IMAP mailbox. Limit OUTREACH_LIVE_ORGS to approved organisation UUIDs. OUTREACH_SES_ENABLED defaults to false. Remove expired identities from the reviewed deployment set once sending stops. Retain bounce handling during the provider retry period.

## Local tests

Run terraform init -backend=false, terraform fmt -check -recursive, terraform validate and terraform test. The three plan tests mock Cloudflare and AWS. No inbox placement is guaranteed.

## Deployment-only checklist (WEB-UI-012)

- [ ] CF-01 With a test registrar account, confirm availability, unsupported extensions and price changes. Check that approval applies to one user and one record. Only with explicit purchase approval exercise registration, status polling and disabled auto-renewal. Verify zone activation separately.
- [ ] AWS-01 Confirm a reviewed plan touches only approved full domains and resources. Reject mismatched zone, external name, excessive IAM grants and duplicate identities.
- [ ] AWS-02 Apply in sandbox. Check DNS from independent resolvers for the SES TXT, three DKIM CNAMEs, bounce MX and SPF and DMARC. Wait for SES identity, DKIM and MAIL FROM success. Break MX in a disposable sandbox and verify fail-closed behavior.
- [ ] AWS-03 Confirm ECS role can check approved identities and send with the assigned configuration set, but cannot use unrelated domains. Confirm sending remains disabled for unlisted organisations and expired domains.
- [ ] AWS-04 Use a verified internal test inbox. Inspect From, Reply-To, TLS, DKIM, SPF, alignment and DMARC. Confirm one diagnostic per address and no marketing content or unrequested external messages.
- [ ] AWS-05 Use synthetic opted-in sandbox contacts. Inspect unique message, footer and one-click unsubscribe. Opt out and verify SES blocks later mail, including from other senders. Verify active blacklist entries suppress before submission.
- [ ] AWS-06 Use SES simulator bounce and complaint destinations. Verify metrics, alerts, account suppression configuration, quota throttling and recovery from ambiguous responses without duplicate delivery.
- [ ] AWS-07 Test multiple ECS tasks, daily resets across time zones and DST, capacity ramp, pause and resume, restart and network failures. Confirm live events never consume simulation recipients or update the public directory.
- [ ] AWS-08 Check expiry, approved decommission plan, preserved subscription history and unaffected transactional mail. Confirm production access, sending quotas and reputation monitoring before any rollout.
