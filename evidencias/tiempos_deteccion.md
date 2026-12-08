| Falla (hora simulada) | Encendida (hora real) | Umbral | Grafana / Prometheus | Alarma CloudWatch + SNS | Equivalente en el incidente real | Post-mortem |
|---|---|---|---|---|---|---|
| agenda_silenciosa (10:12) | 11:51:48 | citas guardadas < 99 % (SLO) | 5 s (0.1 min) | 45 s (0.7 min) | 0 min | 188 min (detectada a las 13:20) |
| db_lenta (11:05) | 12:00:38 | p95 stock/crm > 0,5 s (alerta temprana) | 10 s (0.2 min) | sin alarma CW (se ve en Grafana) | 1 min | 135 min (detectada a las 13:20) |
| gateway_lento (11:40) | 12:06:28 | p95 proveedor > 2 s (SLO) | 20 s (0.3 min) | 43 s (0.7 min) | 2 min | 100 min (detectada a las 13:20) |
| crm_huerfano (12:10) | 12:11:28 | oportunidades con cliente < 99 % | 5 s (0.1 min) | 39 s (0.6 min) | 0 min | 70 min (detectada a las 13:20) |
| gateway_rechazos (12:30) | 12:14:48 | rechazos > 10 % (normal 4 %) | 30 s (0.5 min) | 238 s (4.0 min) | 3 min | 50 min (detectada a las 13:20) |
