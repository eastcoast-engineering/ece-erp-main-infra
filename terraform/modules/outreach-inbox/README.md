# Campaign reply service

Use this stack separately from the [outbound stack](../outreach/README.md). The default creates private storage and queues only. No MX records, domain identity or receipt rule are created until receiving is configured. Use one dedicated, encrypted, access-controlled Terraform state per environment.

An SES receipt rule delivers raw mail to replies/ in the private S3 bucket. S3 publishes object events to an encrypted SQS queue. The backend task can fetch reply objects, receive events and acknowledge them. After five failed delivery attempts the queue moves events to a dead-letter queue for inspection. S3 expires raw messages after 30 days. PostgreSQL stores the matched conversation independently. This service supports shared campaign replies and does not provision IMAP login accounts.

## Activation

1. Choose an AWS region supporting SES receiving. Verify control of the authoritative parent zone. Inspect its current MX records and regional receipt rules first.
2. Run terraform init, terraform validate and terraform test. Set name to a unique short lowercase deployment name, backend_role to the app task role, and receiving to an object with domain, rule_set and exactly one of zone_id (Route 53) or external_zone (externally managed DNS). For external_zone = "example.pp.ua" the domain must be "replies.example.pp.ua". Use a new replies subdomain, such as replies.example.org. The rule set must already exist. This stack never replaces the active rule set.
3. Review the plan and apply separately from registration. With external DNS, publish the TXT and MX in external_dns_records at the authoritative provider using priority 10 for MX. No Route 53 writes occur in that mode. Check SES domain verification, DNS propagation and receipt rule ordering. A rule in an inactive set requires deliberate operator activation after reviewing existing rules. Restrict the backend to this bucket and queue. Use the same AWS region in the application.
4. Pass backend_environment outputs to the worker. Leave IMAP variables empty. The outbound Reply-To address includes a unique recipient token. Only replies from the corresponding submitted address enter Unibox. Other messages remain in the private raw store until expiry.
5. Monitor dead-letter depth, queue age and worker warnings. Investigate before replay. To retire the service, stop new outbound campaigns, allow late replies, remove DNS and rules, drain the queues and follow the approved mail retention policy. The stack refuses to destroy a nonempty bucket.

## Deployment checks for WEB-UI-012

- [x] AWS-09 Development sandbox on 2026-12-17 verified public access block, 30-day retention configuration, synthetic raw email round trip, SQS notification, retry, acknowledgement and removal of all eight test resources. Receiving was disabled.
- [ ] AWS-10 Verify authoritative MX and TXT, SES identity, receipt rule activation and TLS, then send a tagged external test reply to a verified synthetic destination. Check campaign isolation and the corresponding unread status.
- [ ] AWS-11 Verify ECS task permissions, invisible foreign object keys, dead-letter alarms, task restarts and raw mail expiry. Confirm the operational mailbox is unaffected by teardown.

See [SES receiving permissions](https://docs.aws.amazon.com/ses/latest/dg/receiving-email-permissions.html).
