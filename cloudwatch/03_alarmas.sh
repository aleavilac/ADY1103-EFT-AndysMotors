#!/usr/bin/env bash
# =====================================================================
# 03_alarmas.sh - Alarmas de negocio ligadas a metricas personalizadas
# Todas notifican a soporte por SNS al entrar en ALARM y al volver a OK.
# Umbrales derivados de los SLO/SLA del caso (ver README, seccion 4).
# Uso (en la EC2, despues de confirmar SNS):  bash cloudwatch/03_alarmas.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"
: "${TOPIC_ARN:?Ejecuta antes 02_sns.sh}" "${NS:?}"

# Taxonomia FinOps de la EP4 (Plataforma se agrega por alarma)
TAGS=(Key=Entorno,Value=Laboratorio Key=Responsable,Value=alexandra-avila
      Key=CentroDeCostos,Value=CC-4100-TI Key=Proyecto,Value=AndysMotors-Observabilidad
      Key=Sucursal,Value=Central)

# alarma_simple <nombre> <metrica> <umbral> <plataforma> <descripcion>
alarma_simple() {
  aws cloudwatch put-metric-alarm \
    --alarm-name "$1" --alarm-description "$5" \
    --namespace "$NS" --metric-name "$2" \
    --statistic Sum --period 60 \
    --evaluation-periods 1 --datapoints-to-alarm 1 \
    --threshold "$3" --comparison-operator GreaterThanOrEqualToThreshold \
    --treat-missing-data notBreaching \
    --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
    --tags "${TAGS[@]}" "Key=Plataforma,Value=$4"
  echo "OK  $1"
}

# 1) CRITICA (AC-5). SLO de exito de negocio >= 99 %: en operacion normal el
#    valor es 0, por lo tanto UN solo agendamiento descartado ya es un cliente
#    con una cita que no existe. Tolerancia cero, evaluada cada minuto.
alarma_simple andys-agenda-agendamientos-descartados AgendamientosDescartados 1 Agenda \
  "Agenda confirma visitas que no guarda en BD. SLO exito de negocio >= 99%. Revisar despliegue de Agenda."

# 2) CRM: oportunidades sin dueno. Mismo criterio: en normalidad es 0.
alarma_simple andys-crm-oportunidades-sin-cliente OportunidadesSinCliente 1 CRM \
  "Oportunidades del CRM sin cliente asociado. Los vendedores no ven a sus clientes."

# 3) Pagos lentos: SLO de latencia p95 <= 2 s. 3 cobros sobre 2 s en un minuto
#    con el bajo volumen del caso indican degradacion, no un caso aislado.
alarma_simple andys-pagos-lentos PagosLentos 3 Pagos \
  "Cobros sobre 2 s (SLO latencia p95 <= 2 s). Revisar latencia del proveedor externo."

# 4) Tasa de pagos fallidos (metric math). Normal del proveedor: 4 %.
#    Umbral 10 % (2,5 veces lo normal) en 2 minutos seguidos para no alertar
#    por un rechazo aislado con muestras pequenas.
aws cloudwatch put-metric-alarm \
  --alarm-name andys-pagos-tasa-fallo \
  --alarm-description "Pagos rechazados o fallidos sobre 15% sostenido 4 min (normal 4-5%). Riesgo directo de reservas perdidas." \
  --metrics "[
    {\"Id\":\"proc\",\"MetricStat\":{\"Metric\":{\"Namespace\":\"$NS\",\"MetricName\":\"PagosProcesados\"},\"Period\":120,\"Stat\":\"Sum\"},\"ReturnData\":false},
    {\"Id\":\"rech\",\"MetricStat\":{\"Metric\":{\"Namespace\":\"$NS\",\"MetricName\":\"PagosRechazados\"},\"Period\":120,\"Stat\":\"Sum\"},\"ReturnData\":false},
    {\"Id\":\"err\",\"MetricStat\":{\"Metric\":{\"Namespace\":\"$NS\",\"MetricName\":\"PagosFallidos\"},\"Period\":120,\"Stat\":\"Sum\"},\"ReturnData\":false},
    {\"Id\":\"tasa\",\"Expression\":\"100*(rech+err)/proc\",\"Label\":\"Pagos fallidos (%)\",\"ReturnData\":true}
  ]" \
  --evaluation-periods 2 --datapoints-to-alarm 2 \
  --threshold 15 --comparison-operator GreaterThanThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" \
  --tags "${TAGS[@]}" Key=Plataforma,Value=Pagos
echo "OK  andys-pagos-tasa-fallo"

echo
aws cloudwatch describe-alarms --alarm-name-prefix andys- \
  --query 'MetricAlarms[].[AlarmName, StateValue, Threshold]' --output table
