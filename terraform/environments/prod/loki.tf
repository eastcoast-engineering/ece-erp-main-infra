module "loki_storage" {
  source      = "../../modules/loki_storage"
  environment = "prod"
  account_id  = "905611588718"
}
output "loki_bucket" { value = module.loki_storage.bucket }
output "loki_task_role_arn" { value = module.loki_storage.task_role_arn }
