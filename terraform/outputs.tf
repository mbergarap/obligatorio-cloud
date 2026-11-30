# MUESTRA LA DIRECCION WEB DE ONLINE BOUTIQUE.
output "url_online_boutique" {
  description = "URL publica de Online Boutique."
  value       = "http://${module.compute.alb_dns}"

  depends_on = [
    aws_ssm_association.verificar_kubernetes
  ]
}

# MUESTRA LOS GRUPOS DE AUTO SCALING QUE MANTIENEN LOS TRES NODOS K3S.
output "grupos_autoscaling" {
  description = "Grupos de Auto Scaling de los nodos K3s (uno por zona)."
  value       = module.compute.asg_names
}

# MUESTRA EL IDENTIFICADOR DEL SISTEMA DE ARCHIVOS.
output "efs_id" {
  description = "Identificador del sistema de archivos."
  value       = module.storage.efs_id
}

# MUESTRA EL NOMBRE DEL GRUPO DE LOGS DE CLOUDWATCH.
output "grupo_logs" {
  description = "Grupo de CloudWatch Logs con los logs de los nodos y los pods."
  value       = module.logging.log_group_name
}

# MUESTRA EL NOMBRE DEL DASHBOARD DE CLOUDWATCH.
output "dashboard_cloudwatch" {
  description = "Nombre del dashboard de CloudWatch."
  value       = module.monitoring.nombre_dashboard
}
