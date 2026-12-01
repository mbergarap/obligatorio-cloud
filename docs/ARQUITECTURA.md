# Arquitectura

![Arquitectura](arquitectura.png)

## Servicios de AWS utilizados

| Servicio | Uso |
|---|---|
| VPC, subredes, Internet Gateway, NAT Gateway, Elastic IP | Red en 3 AZ: 3 subredes públicas y 3 privadas |
| EC2 + Auto Scaling | 3 servidores K3s, sin IP pública, uno por zona. Cada uno vive en su propio grupo de Auto Scaling de 1 instancia, que lo reemplaza si muere |
| Application Load Balancer | Entrada pública HTTP 80 |
| Amazon EFS | Volumen persistente del pod de Redis |
| AWS Backup | Respaldo diario de EFS |
| Amazon S3 | Copias de los snapshots de etcd (bucket creado al final del arranque por el nodo con `Slot=1`; el estado de Terraform es local) |
| CloudWatch (métricas, alarmas, dashboard, Logs) y SNS | Monitoreo, logs y notificaciones |
| Systems Manager (SSM) | Administración de instancias sin SSH |

## Datos de la infraestructura

| Elemento | Valor |
|---|---|
| Región | `us-east-1` (variable `region`) |
| VPC | `192.168.0.0/16` (variable `cidr_vpc`) |
| Subredes públicas | `192.168.1.0/24`, `192.168.2.0/24`, `192.168.3.0/24` |
| Subredes privadas | `192.168.10.0/24`, `192.168.20.0/24`, `192.168.30.0/24` |
| Zonas de disponibilidad | Las 3 primeras disponibles de la región |
| EC2 | `t3.medium` (variable `tipo_instancia`), Amazon Linux 2023, EBS gp3 40 GiB cifrado |
| K3s | 3 servidores con etcd embebido (quórum 2 de 3), sin Traefik ni ServiceLB |
| Auto Scaling | 3 grupos (`isc-obligatorio-k3s-1..3`) con `min = max = 1`, una zona cada uno, un solo launch template y comprobación de salud EC2 |
| ALB | Público, listener HTTP 80, Target Group TCP 30080, health check `GET /_healthz` esperando 200 (intervalo 10 s, 2 fallos) |
| NAT | 1 por AZ: cada subred privada sale por su propia zona |

## Equivalencia con la solución original

- **Base de datos.** Online Boutique no usa una base relacional: el único dato persistente es el carrito, guardado en Redis. Por eso la capa de persistencia es Redis con AOF (`appendfsync everysec`) sobre EFS cifrado, replicado en 3 AZ. Redis corre con **1 réplica** a propósito: dos instancias escribiendo el mismo AOF sobre NFS lo corromperían. Si el pod o el nodo caen, Kubernetes lo reprograma en otra zona y recupera los datos desde EFS.
- **Respaldos.** Ver [RESPALDOS.md](RESPALDOS.md).

## Tolerancia a fallas

| Falla | Comportamiento |
|---|---|
| Pierde un pod | Kubernetes lo recrea; cada servicio tiene ≥ 2 réplicas |
| Pierde un nodo / una AZ | Quedan 2 de 3 miembros de etcd (quórum); el ALB deja de enviarle tráfico por health check; los pods se reprograman. Su grupo de Auto Scaling lanza un nodo de reemplazo en la misma zona, que se une al clúster solo |
| Fallo del host subyacente o instancia detenida | El grupo de Auto Scaling detecta la instancia no sana, la elimina y lanza otra. La alarma `fuera-de-servicio` avisa por SNS |
| Pierde Redis | Se reprograma y recupera el AOF desde EFS |
| Mantenimiento | `PodDisruptionBudget` (`minAvailable: 1`) en los 10 servicios |

**Límite conocido:** con dos nodos caídos a la vez se pierde el quórum de etcd mientras los reemplazos no se unen (unos minutos). Los grupos tienen tamaño fijo y no escalan: aumentar los servidores K3s pondría en riesgo el quórum.

## Cómo se forma y se repara el clúster

Los tres nodos usan la misma plantilla de arranque (`terraform/modules/compute/nodo.sh.tftpl`). Cada nodo lee de AWS su etiqueta `Slot` (1, 2 o 3) y decide:

- **Slot 1:** si encuentra otro nodo K3s respondiendo en el puerto 6443, se une a él. Si no hay ninguno y tampoco hay nodos antiguos, crea el clúster (`--cluster-init`). Si hay nodos antiguos que no responden, espera hasta 30 minutos antes de crear uno nuevo, para no reemplazar por error un clúster existente.
- **Slots 2 y 3:** esperan a que haya un nodo K3s disponible y se unen a él. Nunca crean el clúster.
- **Descubrimiento:** los nodos se buscan entre sí con `ec2:DescribeInstances` y las etiquetas `Proyecto` y `Componente`; no hace falta un balanceador interno ni una dirección fija.
- **Tienda:** la despliega el nodo con `Slot=1` cuando los tres nodos están listos con su etiqueta de zona. Un nodo de reemplazo no la vuelve a aplicar, para no reiniciar las réplicas que el HPA ya ajustó.
- **Limpieza:** cada nodo ejecuta cada minuto `isc-limpiar-nodos.sh`, que elimina del clúster (y de etcd) los nodos `NotReady` cuya instancia ya no existe. Sin esto, un nodo muerto seguiría contando como miembro de etcd y pondría en riesgo el quórum.

## Escalabilidad

- **Pods:** HPA en el frontend (2–4, CPU 60 %) y en cartservice, checkoutservice, productcatalogservice, recommendationservice y currencyservice (2–4, CPU 70 %).
- **Distribución:** `topologySpreadConstraints` por zona (y por nodo en el frontend).
- **Capacidad:** con las réplicas mínimas los pods piden ~2,5 vCPU y ~2,7 GiB sobre 6 vCPU y 12 GiB del clúster; con todos los HPA al máximo, ~3,9 vCPU.
- **Límite conocido:** los nodos no escalan (3 instancias fijas). Si el HPA agotara la capacidad, haría falta subir `tipo_instancia`.
