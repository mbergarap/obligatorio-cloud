# Pruebas

Registro de evidencia de las pruebas realizadas sobre el despliegue real en AWS Academy (28/11/2026). Los resultados son salidas reales de cada prueba. Los puntos marcados como **pendiente** no se probaron o no se verificaron.

Las horas de los paneles de CloudWatch se muestran en UTC; las de los scripts de PowerShell, en hora local (UTC-3).

## Verificaciones del despliegue

El despliegue se hace solo con `terraform apply`. La asociación de SSM (`terraform/automatizacion.tf`) espera en el servidor principal hasta que K3s y la tienda estén listos: `cloud-init` terminado, 3 nodos `Ready`, frontend con 2 réplicas y HTTP 200 por el ALB. Además se comprobó a mano: 3 EC2 en SSM, 3 nodos `Ready`, microservicios disponibles, Redis `PONG` con AOF, PVC enlazado, HPA/PDB creados, 17 alarmas, grupo de logs, dashboard, plan de AWS Backup, suscripción SNS, ≥ 2 targets sanos y HTTP 200.

Resultado: despliegue completo, 3 nodos `Ready`, 3 targets sanos y HTTP 200 en el ALB.

## 1. Prueba de carga

```powershell
.\pruebas\prueba-carga.ps1 -Pico 100
# en otra terminal, dentro de un nodo: kubectl get hpa -w
```

Perfil (`pruebas/carga.k6.js`): 6 min, calentamiento, subida y pico sostenido. Umbrales: errores < 1 % y p95 < 2 s.

| Dato | Resultado |
|---|---|
| Fecha y pico de usuarios virtuales | 28/11/2026, 100 usuarios virtuales |
| Solicitudes totales / por segundo | 25.676 solicitudes, 70,8 por segundo |
| Errores (%) | 0 % |
| p95 de latencia | 499 ms según k6 (521 ms según CloudWatch) |
| Réplicas máximas alcanzadas por el HPA (frontend) | 4 (el máximo configurado), en unos 2 minutos |
| Alarmas que se dispararon | Ninguna (CPU de los nodos ≤ 43 %) |

Observaciones: el HPA del frontend superó el 170 % de CPU sobre el objetivo del 60 % y escaló de 2 a 4 réplicas. También escaló `currencyservice` (de 2 a 3). Tras terminar la carga, el frontend volvió a 2 réplicas en unos 35 minutos (ventana de estabilización del HPA).

## 2. Falla de una instancia / una AZ

```powershell
.\pruebas\prueba-fallo-instancia.ps1 -Indice 1 -DuracionMinutos 5
```

Detiene una EC2 (equivale a perder una AZ), mide HTTP y targets sanos cada 5 s, la vuelve a iniciar y genera un CSV con el detalle.

> **Nota.** Las secciones 2.1 a 2.4 corresponden a la versión anterior, con instancias EC2 sueltas. Con los grupos de Auto Scaling el script elimina la instancia (en vez de detenerla), espera el nodo de reemplazo y mide cuánto tarda en volver a haber 3 targets sanos. Los resultados de esa versión están en la sección 2.5.

Esta prueba se hizo tres veces. La primera encontró dos fallos de diseño, que se corrigieron antes de la segunda. La segunda mostró que la alarma no avisaba de la caída de un nodo; se corrigió y la tercera lo confirmó.

### 2.1 Primera ejecución (antes de corregir): fallida

| Dato | Resultado |
|---|---|
| Disponibilidad HTTP durante la falla | 5,56 % (1 de 18 consultas con HTTP 200) |
| Mínimo de targets sanos | 0 |
| Recuperación | No se recuperó sola; hubo que reiniciar los frontends a mano |

Los datos salen del resumen que imprimió el script en esa ejecución (el CSV de esta primera ejecución fue sobrescrito por la siguiente y no se conservó).

**Diagnóstico.** Con una sola instancia detenida cayeron los 3 targets. Los nodos de Kubernetes y etcd estaban sanos (quorum 2/3 y 3 nodos `Ready`), pero el health check del ALB (`GET /`, timeout de 5 s) fallaba. En los nodos, `/_healthz` del frontend respondía 200 en 1 ms mientras que `/` se colgaba. Causas:

1. **El liveness del frontend consultaba `/_healthz`**, que responde 200 aunque la página real esté colgada. Los frontends mantienen conexiones gRPC abiertas con cart y currency. Al apagar el nodo, esas conexiones quedaron esperando a pods que ya no existían (sin FIN ni RST) y Kubernetes no reiniciaba el frontend.
2. **Los microservicios estaban casi todos en el mismo nodo.** Se desplegaron cuando solo existía un nodo, así que la restricción de reparto por zona no tuvo con qué repartirlos. Si caía ese nodo, caía casi toda la tienda.

### 2.2 Correcciones

- `kubernetes/app.yaml`: el `livenessProbe` del frontend ahora consulta `/` con `periodSeconds: 10`, `timeoutSeconds: 5` y `failureThreshold: 3`. Un frontend colgado se reinicia solo en unos 30 s.
- Se reiniciaron los deployments para que se repartieran entre los 3 nodos. Resultado: cada servicio con sus 2 réplicas en nodos distintos.

### 2.3 Segunda ejecución (con las correcciones): correcta

La instancia detenida fue la del nodo `ip-192-168-20-189`, el que más pods tenía (10 servicios).

| Dato | Resultado |
|---|---|
| Disponibilidad HTTP durante la falla | 82,35 % (28 de 34 consultas con HTTP 200); 100 % desde los 98 s |
| Mínimo de targets sanos | 2 |
| Tiempo hasta recuperar el servicio (con la instancia aún apagada) | 98 s hasta el primer HTTP 200 |
| Tiempo hasta que el ALB retiró el target | 106 s (los targets sanos pasaron de 3 a 2) |
| Tiempo hasta recuperar 3 targets sanos | El script informó recuperación a 3 targets tras reiniciar la instancia (ver CSV) |
| ¿Llegó la alarma por correo? | No (ver 2.4) |

Durante los primeros 90 s hubo errores (502, 500 y timeouts) mientras el ALB y Kubernetes detectaban la caída. Después, el servicio respondió con HTTP 200 de forma continua durante el resto de la prueba, con una instancia menos, sin intervención manual.

Detalle en `pruebas/resultado-fallo-instancia-2-despues-de-corregir.csv`.

### 2.4 Tercera ejecución (con la alarma corregida): correcta

En la segunda ejecución no llegó ningún correo. La métrica `UnHealthyHostCount` solo marcó 1 durante un minuto: cuando la instancia está detenida, el ALB pasa el target a `unused` y deja de contarlo como no saludable. La alarma `targets-sanos-bajos` avisaba con menos de 2 targets sanos, y con un nodo caído quedan 2. Se cambió el umbral a **menos de 3** (`terraform/modules/monitoring/main.tf`) y se aplicó con `terraform apply` (1 recurso modificado, 0 destruidos).

| Dato | Resultado |
|---|---|
| Disponibilidad HTTP durante la falla | 93,18 % (41 de 44 consultas con HTTP 200) |
| Fallos | 3 `HTTP=0` intercalados en los primeros 90 s; desde los 96 s, 100 % de respuestas 200 |
| Mínimo de targets sanos | 2 |
| Tiempo hasta que el ALB retiró el target | 96 s |
| Recuperación a 3 targets sanos | Sí, tras reiniciar la instancia |
| ¿Llegó la alarma por correo? | Sí: `isc-obligatorio-targets-sanos-bajos` pasó a `ALARM` y llegó el correo (captura en `docs/evidencias/alarma-targets-sanos-bajos-correo.png`) |

Detalle en `pruebas/resultado-fallo-instancia-3-con-alarma.csv`.

![Correo de la alarma targets-sanos-bajos](evidencias/alarma-targets-sanos-bajos-correo.png)

![Target group con los 3 destinos en buen estado tras la recuperación](evidencias/alb-targets-healthy.png)

**Limitación.** El corte inicial de hasta 90 s es el tiempo que tardan en sumarse la detección del ALB (intervalo de 30 s, 2 chequeos) y el reinicio de los frontends. En la versión con Auto Scaling se acortó el intervalo del health check y se cambió su ruta (sección 2.5).

### 2.5 Versión con grupos de Auto Scaling

El script termina la instancia elegida (no la detiene), mide HTTP y targets sanos cada 5 s durante 5 minutos y después espera hasta 25 minutos a que haya 3 targets sanos con el nodo de reemplazo. Se hicieron cinco ejecuciones, cambiando una sola cosa entre ellas:

| # | Nodo eliminado | Configuración del health check del ALB | Disponibilidad | Mín. targets sanos | Recuperación a 3 sanos |
|---|---|---|---|---|---|
| 1 | Slot 2 | Intervalo 30 s, 3 fallos, ruta `/` | 61,3 % | 0 | 324 s |
| 2 | Slot 1 (líder) | Intervalo 30 s, 3 fallos, ruta `/` | 61,3 % | 0 | 304 s |
| 3 | Slot 2 | Intervalo 10 s, 2 fallos, ruta `/` | 50 % | 0 | 306 s |
| 4 | Slot 2 | Intervalo 10 s, 2 fallos, ruta `/_healthz` | 97,3 % | 2 | 308 s |
| 5 | Slot 1 (líder) | Intervalo 10 s, 2 fallos, ruta `/_healthz` | 67,7 % | 1 | 303 s |

Cada ejecución son unas 31 a 37 consultas, así que los porcentajes son órdenes de magnitud y no estadística.

**Lo que funciona en todas las ejecuciones.** El grupo de Auto Scaling lanza el reemplazo en la misma zona y este se une solo al clúster vivo, en unos 5 minutos y sin intervención. Se verificó en el nodo de reemplazo del Slot 1 (el líder): el log dice "YA EXISTE UN CLUSTER K3S: ESTE NODO SE UNE A EL", el clúster queda con 3 nodos `Ready`, el `Deployment frontend` conserva su fecha de creación original (la tienda no se vuelve a aplicar) y los 6 HPA conservan sus réplicas. El script de limpieza elimina el nodo muerto del clúster (log: "SE ELIMINA DEL CLUSTER EL NODO ..., CUYA INSTANCIA YA NO EXISTE"), y el miembro de etcd se retira solo, sin que haga falta el paso de respaldo. Las alarmas por grupo (`cpu`, `memoria`, `disco`) pasaron a `OK`, y las de caída (`targets-sanos-bajos`, `targets-inactivos`, `5xx-balanceador`) se dispararon y avisaron por correo (llegaron 3 correos entre las 15:21 y las 15:22 en la prueba del Slot 1) y volvieron a `OK` al recuperarse.

**Hallazgo 1: un health check profundo convierte un backend caído en caída total.** Con la ruta `/` (la página completa, que consulta todos los backends por gRPC), los dos nodos vivos también fallaban el chequeo mientras Kubernetes seguía enviando peticiones a los pods del nodo caído, y el ALB quedaba con 0 targets sanos. Acortar el intervalo sin cambiar la ruta empeoró el resultado (ejecución 3: 50 %), porque el ALB retiraba antes a los nodos vivos. Con `/_healthz` (el frontend responde sin consultar backends) el ALB retira solo el nodo caído, en unos 20 s, y no baja de 2 targets sanos.

**Hallazgo 2: el tiempo restante depende de qué pods corrían en el nodo caído.** En la ejecución 5, `redis-cart`, un `cartservice` y un `frontend` estaban en el nodo eliminado. Los pods nuevos se crearon unos 150 s después de la caída, y los errores 500 terminan en el segundo 146. `redis-cart` tiene una sola réplica, con persistencia en EFS, así que sin él el carrito falla y la página `/` también. Esos 150 s son el tiempo hasta que Kubernetes marca el nodo `NotReady` (unos 40 s), más hasta 60 s hasta que la limpieza elimina el nodo y libera sus pods, más el arranque del pod. En la ejecución 4 `redis-cart` casi seguro estaba en otro nodo (no se registró su ubicación), y por eso dio 97,3 %.

**Limitación conocida.** Si el nodo que cae aloja a `redis-cart`, el carrito queda caído unos 2 o 3 minutos. Se podría acortar con parámetros de K3s más agresivos (`node-monitor-grace-period`, frecuencia de la limpieza), que afectan al launch template y exigirían reemplazar los nodos, o replicando Redis, lo que cambia la arquitectura. No se hizo; la mejora conseguida con `/_healthz` evita la caída total del sitio.

**Cambios hechos a partir de estas pruebas** (`terraform apply`, 5 recursos modificados, 0 destruidos): health check del ALB con intervalo 10 s, 2 fallos y ruta `/_healthz`, y `fuera-de-servicio-{1..3}` con un solo período de evaluación.

La alarma `fuera-de-servicio-2` no se había disparado en la ejecución 1 porque el grupo reemplazó la instancia antes de completar los dos períodos de un minuto; por eso se bajó a uno.

### 2.6 Verificación final en el despliegue desde cero

El 01/12/2026, con el repositorio entregable clonado y desplegado con un único `terraform apply`, se repitió la prueba sobre el Slot 2, ya con la configuración definitiva del health check (intervalo 10 s, 2 fallos, ruta `/_healthz`).

| # | Nodo eliminado | Configuración del health check del ALB | Disponibilidad | Mín. targets sanos | Recuperación a 3 sanos |
|---|---|---|---|---|---|
| 6 | Slot 2 | Intervalo 10 s, 2 fallos, ruta `/_healthz` | 97,1 % | 2 | 309 s |

De 35 consultas, 34 devolvieron HTTP 200. La única que falló fue la del segundo 34, cuando el ALB aún enviaba tráfico al nodo caído antes de retirarlo. Desde el segundo 42 la tienda respondió siempre, con 2 targets sanos, y el grupo de Auto Scaling recuperó el tercero sin intervención. El resultado coincide con la ejecución 4 (97,3 % y 308 s), así que es reproducible.

La cadena de monitoreo también se comprobó de punta a punta: la terminación de la instancia disparó las alarmas y llegaron los correos de SNS.

Detalle en `pruebas/resultado-final-slot2.csv`.
## 3. Falla de un pod

```bash
kubectl delete pod -l app=frontend --wait=false
kubectl get pods -w
```

| Dato | Resultado |
|---|---|
| Tiempo de recuperación | Pod nuevo en `1/1` en unos 13 s |
| ¿Hubo errores visibles? | No: 90 de 90 consultas HTTP con 200 (1 consulta por segundo), 0 errores |

Con 2 réplicas y un PodDisruptionBudget (`minAvailable: 1`), siempre hay al menos un frontend atendiendo.

## 4. Respaldos

| Prueba | Resultado |
|---|---|
| Existe un recovery point de AWS Backup (EFS) | Sí: trabajo de respaldo `COMPLETED` al 100 % |
| Se restauró el recovery point | **Pendiente (no probado)** |
| Llegan snapshots de etcd a `s3://<nombre_bucket>/snapshots/` (la copia se intenta a los 20 min del arranque y luego cada 12 h) | Sí: snapshot de unos 9,2 MB en el bucket |
| Se probó la restauración de etcd | **Pendiente (no probado)** |
| Llegan logs al grupo de CloudWatch `/isc-obligatorio/k3s` | Sí: streams `<instancia>/pods` y `<instancia>/instalacion` con eventos recientes en las tres instancias |
| Llegan métricas de memoria (`CWAgent`) y las alarmas de memoria/disco salen de «sin datos» | Sí: el namespace `CWAgent` publica `mem_used_percent` y `disk_used_percent`; las alarmas `memoria-*` y `disco-*` pasaron de «sin datos» a `OK` a los pocos minutos del despliegue |

## 5. Despliegue desde cero con `terraform apply`

Se probó en una cuenta de AWS Academy vacía (sin instancias, balanceadores ni buckets), solo con `terraform apply` y sin ningún script ni paso manual. Se hizo en cuatro intentos y cada fallo llevó a una corrección.

| Intento | Resultado | Causa y corrección |
|---|---|---|
| 1 | Una instancia no pudo descargar K3s y su arranque falló; la tienda no se desplegó sola | La descarga se hacía una sola vez. Ahora `primary.sh.tftpl` y `secondary.sh.tftpl` reintentan hasta 8 veces |
| 2 | El servidor principal abortó antes de desplegar la tienda; `terraform apply` terminó con error en `aws_ssm_association.verificar_kubernetes` | `BucketAlreadyExists`: el nombre del bucket de etcd ya lo usaba otra cuenta de AWS (los nombres de bucket son únicos en todo AWS). Con la verificación SSM se vio `cloud-init status: error`. Ahora el paso del bucket va al final, con la tienda ya desplegada |
| 3 | Correcto, sin intervención | Con un `nombre_bucket` único. El apply terminó unos minutos antes de que la tienda respondiera |
| 4 | Correcto, sin intervención, con el código final (bucket al final del arranque) | El apply terminó en unos 8 minutos y la tienda respondió HTTP 200 apenas terminó. El bucket de etcd se creó a las 13:43:38, al final del arranque y con la tienda ya desplegada |

Resultado del tercer intento (83 recursos creados, 0 errores; antes se habían destruido 83 con `terraform destroy`, sin que la vault de AWS Backup bloqueara el borrado):

| Dato | Resultado |
|---|---|
| Nodos K3s | 3 `Ready`, uno por zona |
| Pods | 21 `Running` y `1/1`; cada servicio con sus 2 réplicas en nodos distintos |
| Reinicios | Un reinicio de cada frontend durante el arranque, porque su liveness consulta `/` y esa página necesita a `currencyservice`; después estable |
| Targets del ALB | 3 `healthy` |
| HTTP por el ALB | 200 |
| Verificación SSM | `Success`, tardó unos 3 minutos (13:15:53 a 13:18:46) y terminó con «K3S Y ONLINE BOUTIQUE DISPONIBLES. HTTP 200» |
| Suscripción SNS | Confirmada por correo |

**Limitación observada en el tercer intento.** `terraform apply` dio `Apply complete!` unos 2 o 3 minutos antes de que terminara el script de verificación, así que durante ese tiempo el ALB respondió 502 mientras arrancaban los pods. La tienda quedó disponible sola unos minutos después. En el cuarto intento no se repitió: el apply esperó a la verificación y la tienda respondió 200 de inmediato. Como no se reproduce siempre, conviene comprobar que el ALB responda HTTP 200 antes de usar la URL.

**Requisito.** `nombre_bucket` debe ser único en todo AWS; si ya existe en otra cuenta, el respaldo de etcd a S3 no se configura (la tienda sí queda desplegada).

## Resumen de hallazgos

| Hallazgo | Impacto | Estado |
|---|---|---|
| Liveness del frontend no detectaba la página colgada | Sitio caído tras perder un nodo | Corregido en `kubernetes/app.yaml` |
| Microservicios concentrados en un solo nodo | Un nodo caído tira casi toda la tienda | Corregido: `primary.sh.tftpl` espera a los 3 nodos y a sus etiquetas de zona antes de aplicar `app.yaml` (verificado en el despliegue desde cero, sección 5) |
| La alarma de targets no avisaba al perder un nodo | Caída de un nodo sin notificación | Corregido: umbral `< 3` en `targets-sanos-bajos`, verificado con correo real |
| Corte de hasta 90 s al caer un nodo | Errores visibles breves (3 de 44 consultas en la última prueba) | Mejorado en la versión con Auto Scaling (sección 2.5) |
| La descarga de K3s fallaba una vez y dejaba un nodo sin cluster | Despliegue desde cero incompleto | Corregido: hasta 8 reintentos en el arranque |
| Un `nombre_bucket` ya usado en otra cuenta abortaba el arranque antes de desplegar la tienda | Tienda sin desplegar | Corregido: el paso del bucket se hace al final (verificado en el cuarto intento) |
| `terraform apply` terminó unos minutos antes de que la tienda respondiera (una de las dos veces que se vio) | 502 breve tras el apply | No reproducible siempre; documentado, comprobar HTTP 200 |
| Health check `/` del ALB (profundo) dejaba el sitio sin targets sanos al caer un nodo | Caída total de 1 a 2 minutos (50 a 61 % de disponibilidad) | Corregido: ruta `/_healthz`, intervalo 10 s, 2 fallos (sección 2.5) |
| `redis-cart` tiene una sola réplica | Si cae su nodo, el carrito falla 2 a 3 minutos (67,7 % en la ejecución 5) | Documentado como limitación conocida (sección 2.5) |
| Repetición final en el despliegue desde cero | Disponibilidad 97,1 %, recuperación en 309 s, sin intervención | Verificado (sección 2.6) |
