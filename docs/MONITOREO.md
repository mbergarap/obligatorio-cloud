# Monitoreo y logs

Código en `terraform/modules/monitoring` y `terraform/modules/logging`.

## Alarmas (17, notifican por SNS al correo configurado)

| Alarma | Condición |
|---|---|
| `…-cpu-{1..3}` | CPU > 80 % durante 10 min (por grupo de Auto Scaling) |
| `…-memoria-{1..3}` | Memoria > 85 % durante 10 min (CloudWatch Agent, agregada por grupo de Auto Scaling) |
| `…-disco-{1..3}` | Disco raíz > 85 % (CloudWatch Agent, agregada por grupo de Auto Scaling) |
| `…-fuera-de-servicio-{1..3}` | El grupo de Auto Scaling de la zona tiene menos de 1 instancia en servicio (`GroupInServiceInstances`): avisa de la pérdida del nodo mientras el grupo lo reemplaza |
| `…-targets-inactivos` | Algún target del ALB sin salud |
| `…-targets-sanos-bajos` | Menos de 3 targets sanos (se perdio un nodo) |
| `…-5xx-aplicacion` | > 10 respuestas 5xx de la aplicación en 5 min |
| `…-5xx-balanceador` | > 5 respuestas 5xx generadas por el ALB en 5 min |
| `…-latencia-p95` | p95 del tiempo de respuesta > 2 s |

La suscripción SNS requiere **confirmar el correo** que envía AWS.

## Dashboard

`isc-obligatorio-panel` en CloudWatch: solicitudes y 5xx, latencia (promedio y p95), targets sanos/no sanos, CPU y memoria por nodo (por grupo de Auto Scaling), y los últimos logs de los pods.

## Logs centralizados

| Origen | Destino | Retención |
|---|---|---|
| Logs de los pods (`/var/log/pods`) y de instalación de K3s | CloudWatch Logs, grupo `/isc-obligatorio/k3s` | `dias_retencion_logs` (14) |

El CloudWatch Agent se instala desde `user_data`. Es opcional: si falla, no impide levantar K3s. Para consultar: CloudWatch → Logs Insights → grupo `/isc-obligatorio/k3s`.

## Limitaciones

- Los logs de acceso del ALB **no están habilitados**: crear el bucket con Terraform fue rechazado por la política de AWS Academy (ver `COMPATIBILIDAD-AWS-ACADEMY.md`). El ALB se observa con sus métricas, alarmas y el dashboard.
- Las métricas por nodo se agregan por grupo de Auto Scaling (el ID de instancia cambia al reemplazar un nodo). Cada grupo tiene una sola instancia, así que equivale a la métrica del nodo.
- Los nodos ya creados no reciben cambios de `user_data`: solo los nodos nuevos usan la plantilla actualizada.
- Las métricas de memoria y disco dependen de que el agente funcione; si no, esas alarmas quedan en estado «sin datos» y no disparan.
