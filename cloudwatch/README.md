# CloudWatch: logs centralizados, metricas personalizadas, alarmas y dashboard

El formato JSON no admite comentarios, por eso la configuracion del agente se explica aqui.

## amazon-cloudwatch-agent.json

| Clave | Valor | Por que |
|---|---|---|
| `agent.run_as_user` | `root` | Los archivos de `/var/log/andysmotors/` los crean los contenedores como root |
| `agent.logfile` | log propio del agente | Diagnostico si un archivo no llega a CloudWatch |
| `logs.force_flush_interval` | `5` | Envia los eventos cada 5 s: reduce el tiempo entre el error y la alarma |
| `collect_list[].file_path` | un archivo por plataforma | Las seis plataformas escriben JSON en `/var/log/andysmotors/<plataforma>.log` |
| `collect_list[].log_group_name` | `/andysmotors/plataformas` | Un solo Log Group: una consulta de Logs Insights cruza todas las plataformas |
| `collect_list[].log_stream_name` | nombre de la plataforma | Un stream por plataforma: se filtra el origen sin parsear el mensaje |
| `collect_list[].filters` | excluye `"ruta":"/(metrics\|health)"` | Cada scrape de Prometheus (cada 10 s x 6 plataformas) y cada health check genera una linea de log sin valor de negocio. Se descartan en el origen: menos GB ingeridos a USD 0,50/GB |
| `collect_list[].retention_in_days` | `14` | Un grupo que nunca expira acumula costo de almacenamiento sin limite (hallazgo FinOps) |

**Decision FinOps:** el agente NO publica metricas de host (memoria, disco). node_exporter ya las entrega
gratis a Prometheus; duplicarlas en CloudWatch costaria USD 0,30 por metrica al mes sin aportar
informacion nueva. Tampoco se usa la clase de logs Infrequent Access (mitad de precio): no admite filtros metricos, y la alarma de negocio depende de ellos.

## Scripts (se ejecutan en la EC2, en orden)

| Script | Que hace |
|---|---|
| `01_filtros_metricos.sh` | Convierte eventos de log en metricas del namespace `AndysMotors` |
| `02_sns.sh` | Crea el topico `andys-soporte-alertas` y suscribe el correo de soporte |
| `03_alarmas.sh` | Crea las alarmas de negocio ligadas a las metricas personalizadas |
| `04_consultas_insights.sh` | Guarda las consultas de Logs Insights usadas en el analisis |
| `05_dashboard.sh` | Publica `dashboard-unificado.json` como dashboard `AndysMotors-Incidente` |

## Flujo de trazabilidad de la metrica personalizada

```
agenda (contenedor) -> /var/log/andysmotors/agenda.log  {"mensaje":"agendamiento descartado sin persistir", "request_id":..., "sucursal":...}
  -> CloudWatch Agent (cada 5 s) -> Log Group /andysmotors/plataformas, stream "agenda"
  -> Filtro metrico { $.mensaje = "agendamiento descartado sin persistir" }
  -> Metrica AndysMotors/AgendamientosDescartados (Sum, 60 s)
  -> Alarma andys-agenda-agendamientos-descartados (>= 1 en 1 minuto)
  -> Topico SNS andys-soporte-alertas -> correo a soporte
```
