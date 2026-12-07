#!/usr/bin/env bash
# =====================================================================
# 04_consultas_insights.sh - Consultas guardadas de CloudWatch Logs Insights
# Quedan en Logs Insights > Consultas guardadas, carpeta AndysMotors.
# Uso (en la EC2):  bash cloudwatch/04_consultas_insights.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"

guardar() {  # guardar <nombre> <consulta>
  aws logs put-query-definition --name "AndysMotors/$1" \
    --log-group-names "$LOG_GROUP" --query-string "$2" --query 'queryDefinitionId' --output text
  echo "OK  $1"
}

guardar "01 Agendamientos perdidos por sucursal" \
'filter mensaje = "agendamiento descartado sin persistir"
| stats count(*) as perdidos by sucursal
| sort perdidos desc'

guardar "02 Agendamientos perdidos por minuto" \
'filter mensaje = "agendamiento descartado sin persistir"
| stats count(*) as perdidos by bin(1m)'

guardar "03 Latencia p95 de Pagos (ms)" \
'filter servicio = "pagos" and ruta = "/api/pagos"
| stats pct(duracion_ms, 95) as p95_ms, count(*) as pagos by bin(1m)'

guardar "04 Advertencias y errores por plataforma" \
'filter nivel in ["warn", "error"]
| stats count(*) as eventos by servicio, mensaje
| sort eventos desc'

guardar "05 Trazabilidad por request_id" \
'fields @timestamp, servicio, nivel, mensaje, request_id, sucursal
| filter nivel in ["warn", "error"]
| sort @timestamp desc
| limit 50'
