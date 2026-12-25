variable "logging_sidecar" {
  type = object({
    image               = string
    push_url            = string
    token_parameter_arn = string
  })
  default     = null
  description = "Optional private Alloy image, TLS Loki push endpoint and SSM SecureString ARN."
  validation {
    condition = var.logging_sidecar == null ? true : (
      can(regex("^https://[A-Za-z0-9.-]+(:[0-9]+)?/loki/api/v1/push$", var.logging_sidecar.push_url)) &&
      can(regex("^arn:aws:ssm:[a-z0-9-]+:[0-9]{12}:parameter/", var.logging_sidecar.token_parameter_arn)) &&
      can(regex("^[^[:space:]@]+@sha256:[a-f0-9]{64}$", var.logging_sidecar.image))
    )
    error_message = "Use a private HTTPS push URL, SSM parameter ARN and a pinned Alloy image."
  }
}

locals {
  logging_containers = [for cfg in var.logging_sidecar[*] : {
    name              = "service-logs"
    image             = cfg.image
    essential         = false
    memoryReservation = 128
    command = [
      "run", "--disable-reporting", "--storage.path=/tmp/alloy",
      "--server.http.listen-addr=127.0.0.1:12345", "/etc/alloy/config.alloy"
    ]
    environment = [{ name = "LOKI_PUSH_URL", value = cfg.push_url }]
    secrets     = [{ name = "LOKI_GATEWAY_TOKEN", valueFrom = cfg.token_parameter_arn }]
  }]
  logging_environment = var.logging_sidecar == null ? {} : {
    LOG_ENVIRONMENT = var.environment
    LOKI_URL        = "http://127.0.0.1:3500"
  }
}
