module "loki_storage" {
  source      = "../../modules/loki_storage"
  environment = "dev"
  account_id  = "964308144304"
}
output "loki_bucket" { value = module.loki_storage.bucket }
output "loki_task_role_arn" { value = module.loki_storage.task_role_arn }

variable "logging_sidecar" {
  type = object({
    image               = string
    push_url            = string
    token_parameter_arn = string
  })
  default = null
}
