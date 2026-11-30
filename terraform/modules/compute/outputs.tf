# MUESTRA LOS NOMBRES DE LOS GRUPOS DE AUTO SCALING DE LOS NODOS K3S.
output "asg_names" {
  value = aws_autoscaling_group.k3s[*].name
}

# MUESTRA LA DIRECCIÓN DNS DEL BALANCEADOR DE CARGA.
output "alb_dns" {
  value = aws_lb.alb.dns_name
}

# MUESTRA EL SUFIJO ARN DEL BALANCEADOR DE CARGA PARA EL MONITOREO.
output "alb_arn_suffix" {
  value = aws_lb.alb.arn_suffix
}

# MUESTRA EL SUFIJO ARN DEL GRUPO DE DESTINOS PARA EL MONITOREO.
output "target_group_suffix" {
  value = aws_lb_target_group.web.arn_suffix
}
