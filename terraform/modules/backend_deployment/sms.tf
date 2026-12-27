resource "aws_sqs_queue" "sms_dead" {
  name                      = "${local.name_prefix}-sms-dead"
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "sms" {
  name                       = "${local.name_prefix}-sms"
  sqs_managed_sse_enabled    = true
  receive_wait_time_seconds  = 20
  visibility_timeout_seconds = 120
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.sms_dead.arn
    maxReceiveCount     = 5
  })
}

resource "aws_iam_role_policy" "sms_publish" {
  name = "${local.name_prefix}-sms-publish"
  role = aws_iam_role.ecs_task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sqs:SendMessage"
      Resource = aws_sqs_queue.sms.arn
    }]
  })
}

# Admin runs outside of Main's ECS task. Attach only to the staff gateway role.
resource "aws_iam_policy" "sms_consume" {
  name = "${local.name_prefix}-sms-consume"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage"]
      Resource = aws_sqs_queue.sms.arn
    }]
  })
}

output "sms_queue_url" {
  value = aws_sqs_queue.sms.url
}

output "sms_consumer_policy_arn" {
  value = aws_iam_policy.sms_consume.arn
}
