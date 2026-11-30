
# DEFINE EL PREFIJO UTILIZADO PARA IDENTIFICAR LOS RECURSOS DE MONITOREO.
variable "nombre_proyecto" {
  description = "Prefijo usado en los nombres de los recursos."
  type        = string
}

# DEFINE LA REGION DE AWS DONDE SE CONFIGURAN LOS RECURSOS DE MONITOREO.
variable "region" {
  description = "Region de AWS."
  type        = string
}

# ESTABLECE EL CORREO ELECTRONICO QUE RECIBIRA LAS NOTIFICACIONES DE ALERTAS SNS.
variable "alerta_mail" {
  description = "Correo electronico que recibira las alertas SNS."
  type        = string
}

# IDENTIFICA EL BALANCEADOR ALB PARA CONSULTAR SUS METRICAS EN CLOUDWATCH.
variable "alb_arn_suffix" {
  description = "Sufijo del ARN del ALB (dimension LoadBalancer)."
  type        = string
}

# IDENTIFICA EL TARGET GROUP PARA MONITOREAR LA SALUD DE SUS DESTINOS.
variable "target_group_suffix" {
  description = "Sufijo del ARN del Target Group (dimension TargetGroup)."
  type        = string
}

# RECIBE LOS NOMBRES DE LOS GRUPOS DE AUTO SCALING DE LOS NODOS K3S QUE SERAN MONITOREADOS.
variable "asg_names" {
  description = "Nombres de los tres grupos de Auto Scaling de los nodos K3s."
  type        = list(string)
}

# IDENTIFICA EL GRUPO DE CLOUDWATCH LOGS UTILIZADO PARA CONSULTAR LOS REGISTROS DE K3S.
variable "log_group" {
  description = "Grupo de CloudWatch Logs de los nodos."
  type        = string
}
