# Uso de inteligencia artificial generativa

## Herramienta

Se utilizó **Claude** (Anthropic) como asistente durante el desarrollo del obligatorio.

## Contexto de uso

- **Código de Terraform y scripts:** apoyo en el diseño de los módulos, la configuración de K3s con grupos de Auto Scaling y los scripts de arranque, de limpieza y de pruebas en PowerShell.
- **Corrección de errores:** análisis de los errores de despliegue y de las salidas de las pruebas, con propuestas de corrección.
- **Pruebas:** diseño de los escenarios de carga y de falla de un nodo, y análisis de resultados de las pruebas.
- **Documentación:** redacción y revisión de los documentos de `docs/` y del README.

## Verificación

Todo el código y las pruebas se ejecutaron en una cuenta de AWS Academy. Los resultados de `docs/PRUEBAS.md` son salidas reales de esas ejecuciones, y las decisiones de diseño fueron revisadas y entendidas por los integrantes del equipo. Las limitaciones conocidas (por ejemplo, la réplica única de `redis-cart`) están documentadas en lugar de ocultarse.