# OBTIENE LA IMAGEN AMAZON LINUX 2023 PARA LOS SERVIDORES EC2.
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# OBTIENE LAS ETIQUETAS PREDETERMINADAS DEL PROVEEDOR PARA APLICARLAS A LAS INSTANCIAS.
data "aws_default_tags" "actuales" {}

# GENERA UN TOKEN ALEATORIO PARA LA AUTENTICACIÓN DEL CLÚSTER K3S.
resource "random_password" "k3s_token" {
  length  = 40
  special = false
}

# CREA LA PLANTILLA DE LANZAMIENTO COMUN A LOS TRES NODOS K3S.
# EL ROL DE CADA NODO (INICIAR EL CLUSTER O UNIRSE) SE DECIDE AL ARRANCAR SEGUN SU ETIQUETA SLOT.
resource "aws_launch_template" "k3s" {
  name_prefix            = "${var.nombre_proyecto}-k3s-"
  image_id               = data.aws_ami.al2023.id
  instance_type          = var.tipo_instancia
  vpc_security_group_ids = [var.k3s_sg_id]

  iam_instance_profile {
    name = "LabInstanceProfile"
  }

  # ENTREGA A LOS NODOS LOS DATOS NECESARIOS PARA INSTALAR K3S Y ONLINE BOUTIQUE.
  # EL SCRIPT SE ENVIA COMPRIMIDO CON GZIP PORQUE EC2 LIMITA EL USER DATA A 16 KB. CLOUD-INIT LO DESCOMPRIME SOLO.
  user_data = base64gzip(templatefile("${path.module}/nodo.sh.tftpl", {
    token            = random_password.k3s_token.result
    etcd_bucket      = var.etcd_bucket
    region           = var.region
    k3s_version      = var.version_k3s
    log_group        = var.log_group
    manifest_b64gzip = var.manifest_b64gzip
    efs_id           = var.efs_id
    nombre_proyecto  = var.nombre_proyecto
  }))

  # EXIGE IMDSV2 Y PERMITE LEER LAS ETIQUETAS DE LA INSTANCIA DESDE EL SERVICIO DE METADATOS.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
    instance_metadata_tags      = "enabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = 40
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # APLICA LAS ETIQUETAS DEL PROYECTO A LAS INSTANCIAS Y A SUS DISCOS.
  tag_specifications {
    resource_type = "instance"
    tags          = data.aws_default_tags.actuales.tags
  }

  tag_specifications {
    resource_type = "volume"
    tags          = data.aws_default_tags.actuales.tags
  }
}

# CREA UN GRUPO DE AUTO SCALING POR ZONA, CADA UNO CON EXACTAMENTE UN NODO K3S.
# SI UN NODO MUERE, SU GRUPO LANZA UN REEMPLAZO EN LA MISMA ZONA.
# LA CANTIDAD FIJA EVITA ESCALAR LOS SERVIDORES Y PONER EN RIESGO EL QUORUM DE ETCD.
resource "aws_autoscaling_group" "k3s" {
  count                     = 3
  name                      = "${var.nombre_proyecto}-k3s-${count.index + 1}"
  min_size                  = 1
  max_size                  = 1
  desired_capacity          = 1
  vpc_zone_identifier       = [var.private_subnets[count.index]]
  target_group_arns         = [aws_lb_target_group.web.arn]
  health_check_type         = "EC2"
  health_check_grace_period = 300
  metrics_granularity       = "1Minute"

  enabled_metrics = [
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupTotalInstances"
  ]

  launch_template {
    id      = aws_launch_template.k3s.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.nombre_proyecto}-k3s-${count.index + 1}"
    propagate_at_launch = true
  }

  tag {
    key                 = "Slot"
    value               = tostring(count.index + 1)
    propagate_at_launch = true
  }

  tag {
    key                 = "Componente"
    value               = "k3s"
    propagate_at_launch = true
  }
}

# CREA EL BALANCEADOR DE CARGA PÚBLICO DE ONLINE BOUTIQUE.
resource "aws_lb" "alb" {
  name               = "${var.nombre_proyecto}-alb"
  internal           = false
  load_balancer_type = "application"
  subnets            = var.public_subnets
  security_groups    = [var.alb_sg_id]
}

# CONFIGURA EL GRUPO DE DESTINOS DEL ALB PARA LOS SERVIDORES K3S.
# LOS GRUPOS DE AUTO SCALING REGISTRAN Y RETIRAN LOS NODOS SOLOS.
# EL CHEQUEO CADA 10 SEGUNDOS Y 2 FALLOS SEGUIDOS RETIRAN UN NODO CAIDO EN UNOS 20 SEGUNDOS.
resource "aws_lb_target_group" "web" {
  name        = "${var.nombre_proyecto}-web"
  port        = 30080
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  health_check {
    path                = "/_healthz"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
    timeout             = 5
  }
}

# CONFIGURA EL LISTENER HTTP DEL ALB PARA DISTRIBUIR LAS SOLICITUDES.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}
