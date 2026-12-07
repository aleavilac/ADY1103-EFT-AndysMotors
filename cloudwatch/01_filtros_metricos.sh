#!/usr/bin/env bash
# =====================================================================
# 01_filtros_metricos.sh - Metricas personalizadas desde los logs (AC-5)
# Convierte eventos de los logs JSON en metricas del namespace AndysMotors.
# OJO: un filtro solo cuenta los eventos que llegan DESPUES de crearlo.
# Uso (en la EC2):  bash cloudwatch/01_filtros_metricos.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"                       # LOG_GROUP, NS, region
: "${LOG_GROUP:?Falta LOG_GROUP en ~/vars.sh}" "${NS:?Falta NS en ~/vars.sh}"

# crear <nombre-filtro> <patron JSON> <nombre-metrica>
crear() {
  aws logs put-metric-filter \
    --log-group-name "$LOG_GROUP" \
    --filter-name "$1" \
    --filter-pattern "$2" \
    --metric-transformations "metricName=$3,metricNamespace=$NS,metricValue=1,defaultValue=0,unit=Count"
  echo "OK  $1  ->  $NS/$3"
}

# Negocio: agendamiento respondido 201 pero NO guardado (escenario agenda_silenciosa)
crear agendamientos-descartados \
  '{ $.mensaje = "agendamiento descartado sin persistir" }' \
  AgendamientosDescartados

# Negocio: oportunidad del CRM sin cliente asociado (escenario crm_huerfano)
crear oportunidades-sin-cliente \
  '{ $.mensaje = "oportunidad creada sin cliente asociado" }' \
  OportunidadesSinCliente

# Pagos: total de intentos de pago (denominador de la tasa de fallo)
crear pagos-procesados \
  '{ ($.servicio = "pagos") && ($.mensaje = "peticion atendida") && ($.ruta = "/api/pagos") && ($.metodo = "POST") }' \
  PagosProcesados

# Pagos: rechazados por el proveedor (HTTP 402, escenario gateway_rechazos)
crear pagos-rechazados \
  '{ ($.servicio = "pagos") && ($.ruta = "/api/pagos") && ($.status = 402) }' \
  PagosRechazados

# Pagos: error tecnico del cobro (HTTP 502: timeout o error del proveedor)
crear pagos-fallidos \
  '{ ($.servicio = "pagos") && ($.ruta = "/api/pagos") && ($.status = 502) }' \
  PagosFallidos

# Pagos: cobros que superan el SLO de latencia (p95 <= 2 s, escenario gateway_lento)
crear pagos-lentos \
  '{ ($.servicio = "pagos") && ($.ruta = "/api/pagos") && ($.duracion_ms > 2000) }' \
  PagosLentos

# Tecnico: fallas al llamar a una dependencia (otra plataforma o el proveedor)
crear errores-dependencias \
  '{ ($.mensaje = "timeout llamando a una dependencia") || ($.mensaje = "error de red llamando a una dependencia") || ($.mensaje = "el proveedor externo devolvio un error") }' \
  ErroresDependencias

echo
aws logs describe-metric-filters --log-group-name "$LOG_GROUP" \
  --query 'metricFilters[].[filterName, metricTransformations[0].metricName]' --output table
