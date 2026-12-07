# Consultas PromQL - Andys Motors

Todas las metricas de las plataformas llevan el label `servicio`. Las rutas `/metrics` y `/health`
se excluyen de las metricas RED: son el scrape de Prometheus y los health checks, no trafico de clientes.

## A. Consultas orientadas a fallas de infraestructura (criterio 4 de la pauta)

### Q1. Latencia p95 por plataforma (detecta `db_lenta` y `gateway_lento`)
```promql
histogram_quantile(0.95,
  sum by (servicio, le) (
    rate(http_request_duration_seconds_bucket{route!~"/metrics|/health"}[1m])
  )
)
```
Optimizacion: `sum by (servicio, le)` agrega ANTES de calcular el percentil, conservando solo el label
`le` que `histogram_quantile` necesita. Una serie por plataforma en vez de una por ruta y codigo.

### Q2. Latencia p95 del proveedor externo de pagos (aisla `gateway_lento`)
```promql
histogram_quantile(0.95,
  sum by (le) (
    rate(dependencia_request_duration_seconds_bucket{servicio="pagos", destino="gateway-externo"}[1m])
  )
)
```
Separa "Pagos esta lento" de "el proveedor del que dependemos esta lento". La CPU no cambia.

### Q3. Disponibilidad por plataforma: % de respuestas no-5xx (SLI de disponibilidad)
```promql
100 * (1 -
  sum by (servicio) (rate(http_requests_total{status_code=~"5..", route!~"/metrics|/health"}[5m]))
  /
  sum by (servicio) (rate(http_requests_total{route!~"/metrics|/health"}[5m]))
)
```
SLO 99,5 % y SLA 99,0 % (post-mortem 2.3). Pagos responde 502 cuando el proveedor falla.

### Q4. Tasa de pagos rechazados por el proveedor (aisla `gateway_rechazos`)
```promql
100 * sum(rate(pagos_total{resultado="rechazado"}[2m]))
    / sum(rate(pagos_total[2m]))
```
Lo normal es 4 %. Sobre 10 % (2,5 veces lo normal) es anomalo.

### Q5. Contraste: CPU de la EC2 (%) - "lo que se miraba"
```promql
100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[1m])))
```
Durante `agenda_silenciosa` y `crm_huerfano` sigue baja: la infraestructura no ve fallas de negocio.

### Q6. Memoria usada de la EC2 (%)
```promql
100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)
```

### Q7. Targets caidos
```promql
count(up == 0) or vector(0)
```

## B. Negocio (dashboard ejecutivo)

| Panel | Consulta |
|---|---|
| Citas realmente guardadas (%) | `100 * sum(increase(agendamientos_confirmados_total[2m])) / sum(increase(agendamientos_solicitados_total[2m]))` |
| Citas por minuto: pedidas | `sum(rate(agendamientos_solicitados_total[2m])) * 60` |
| Citas por minuto: guardadas | `sum(rate(agendamientos_confirmados_total[2m])) * 60` |
| Citas fantasma por sucursal | `sum by (sucursal) (increase(agendamientos_solicitados_total[$__range])) - sum by (sucursal) (increase(agendamientos_confirmados_total[$__range]))` |
| Oportunidades con cliente (%) | `100 * sum(increase(oportunidades_vinculadas_total[2m])) / sum(increase(oportunidades_creadas_total[2m]))` |
| Resultado de los pagos | `sum by (resultado) (increase(pagos_total[$__range]))` |
| Pagos rechazados o fallidos (%) | `100 * sum(rate(pagos_total{resultado=~"rechazado\|error"}[2m])) / sum(rate(pagos_total[2m]))` |
| Dinero cobrado por minuto (CLP) | `sum(rate(monto_transado_clp_total[2m])) * 60` |

## C. Costos y Perdidas (parametros del post-mortem, seccion 4.2)

Valor esperado de cada evento perdido = margen bruto CLP 1.332.000 x conversion:
agendamiento CLP 279.720 (21 %), oportunidad CLP 186.480 (14 %), reserva pagada CLP 1.132.200 (85 %).
En pagos solo cuenta el exceso sobre la tasa normal de 4 %, y solo el 22 % que abandona la compra.

### C1. Perdida estimada acumulada en el rango del dashboard (CLP)
```promql
  clamp_min(sum(increase(agendamientos_solicitados_total[$__range])) - sum(increase(agendamientos_confirmados_total[$__range])), 0) * 279720
+ clamp_min(sum(increase(oportunidades_creadas_total[$__range])) - sum(increase(oportunidades_vinculadas_total[$__range])), 0) * 186480
+ clamp_min(sum(increase(pagos_total{resultado=~"rechazado|error"}[$__range])) - 0.04 * sum(increase(pagos_total[$__range])), 0) * 0.22 * 1132200
```

### C2. Ritmo de perdida (CLP por minuto), una consulta por origen
```promql
clamp_min(sum(rate(agendamientos_solicitados_total[2m])) - sum(rate(agendamientos_confirmados_total[2m])), 0) * 60 * 279720
```
```promql
clamp_min(sum(rate(oportunidades_creadas_total[2m])) - sum(rate(oportunidades_vinculadas_total[2m])), 0) * 60 * 186480
```
```promql
clamp_min(sum(rate(pagos_total{resultado=~"rechazado|error"}[2m])) - 0.04 * sum(rate(pagos_total[2m])), 0) * 60 * 0.22 * 1132200
```

### C3. Costo de la observabilidad (CLP por hora)
```promql
vector(COSTO_HORA_CLP)
```
`COSTO_HORA_CLP` sale de la proyeccion financiera del README (costo mensual en USD x 950 / 730 h).

### C4. Perdida evitada por cada peso invertido en observar (veces)
```promql
(C2_agenda + C2_crm + C2_pagos) * 60 / COSTO_HORA_CLP
```
