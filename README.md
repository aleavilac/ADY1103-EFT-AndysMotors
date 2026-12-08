# Andys Motors · Plan de mejora de observabilidad tras el incidente INC-2026-1114

**Evaluación Final Transversal · ADY1103 Monitoreo y Observabilidad · Duoc UC**
**Autora:** Alexandra Avila · **Rol:** Ingeniera de Observabilidad e Infraestructura · **Fecha:** diciembre de 2026

---

## Declaración de uso de Inteligencia Artificial

| Aspecto | Detalle |
|---|---|
| **Herramienta** | Claude (Anthropic), en modo conversación con acceso al repositorio del caso entregado por el docente |
| **Propósito** | 1) Analizar la pauta, el post-mortem y el script de simulación para planificar el trabajo. 2) Generar un tiempo aproximado en fase de implementación de las simulaciones, implementaciones y analisis de los archivos de configuración y scripts (Prometheus, Grafana, CloudWatch Agent, filtros métricos, alarmas, etiquetado y cálculo de tiempos de detección). 3) Resolver dudas y errores durante la implementación (rutas, comandos, configuración de paneles). 4) Redactar la estructura de este informe a partir de los datos obtenidos en la simulación. |
| **Trabajo propio** | Despliegue y operación de toda la infraestructura en AWS Learner Lab, construcción de los tres dashboards en Grafana, diseño de scripts, ejecución del ensayo y de la simulación oficial, toma de todas las evidencias, validación de cada resultado y decisiones de ajuste (umbral de la alarma de pagos, línea base de pagos, nombres de evidencias). |

**Prompts principales utilizados (texto literal):**

1. *"Lee, analiza detalladamente lo solicitado en EFT de monitoreo y observabilidad, toma en cuenta que debemos ocupar este link en su lugar al que se muestra en las instrucciones (…), el repo ya fue subido al contexto igualmente para tu análisis completo. Revisa los hitos, las cosas importantes a considerar como una previa."*
2. *"Toma en cuenta esto para la presentación (…) seguiré tus recomendaciones. Esta es la taxonomía ocupada en EP4: (…)"*
3. Prompts de soporte durante la implementación, *"veo que pagos rechazados o fallidos va fluctuando, ¿eso está bien?"*, *"actualiza con estas horas el guion de toda la guía"*.
4. *"Vamos con el informe."*

El registro completo de prompts está en [`docs/prompts-ia.md`](docs/prompts-ia.md). Todo el contenido generado fue revisado, ejecutado y validado por la autora.

---

## Índice

1. [Introducción](#1-introducción)
2. [Planteamiento del problema](#2-planteamiento-del-problema)
3. [Objetivos de la observabilidad](#3-objetivos-de-la-observabilidad)
4. [Desarrollo de la solución](#4-desarrollo-de-la-solución)
5. [Conclusiones](#5-conclusiones)

---

## 1. Introducción

**Andys Motors** es una automotora que comercializa vehículos nuevos y usados en cinco sucursales: Santiago Centro, Providencia, Maipú, Concepción y Viña del Mar. Su modelo de negocio es omnicanal y su sitio web **no vende**: el cliente consulta el catálogo, solicita contacto y **agenda una visita**. La venta la cierra un ejecutivo en el **CRM**, y la reserva o el pie se cobra en la **plataforma de Pagos**, que autoriza cada transacción con un **proveedor externo**.

En este rubro cada visita agendada es una oportunidad de venta de alto valor: el ticket promedio es de CLP 14.800.000, con un margen bruto de CLP 1.332.000 por venta. Por eso una falla que no corta el servicio, pero que impide que la visita, la oportunidad o el pago se concreten, tiene un costo directo y alto, aunque la infraestructura se vea sana.

La plataforma tecnológica está compuesta por seis servicios (sitio web, stock, agenda, CRM, pagos y el proveedor externo simulado), una base de datos central y un balanceador HAProxy:

```
Cliente --> HAProxy --> Sitio web --> Stock
                                  --> Agenda  --\
                                  --> CRM     ---+--> Base de datos central
Caja    --> HAProxy --> Pagos ------------------/
                          \--> Proveedor externo de pagos
```

Este informe documenta el **plan de mejora de observabilidad** encargado tras el incidente INC-2026-1114 (acciones correctivas AC-1 a AC-7 del post-mortem), su implementación en AWS y su validación reproduciendo el incidente.

---

## 2. Planteamiento del problema

### 2.1 El incidente según el post-mortem

El sábado 14 de noviembre de 2026, durante la **Feria de Usados Certificados**, la campaña comercial más importante del semestre, cuatro fallas se encadenaron entre las 10:12 y las 14:50:

| Hora | Falla | Efecto en el negocio |
|---|---|---|
| 10:12 | **Agenda 2.3.0** responde `201 Created` pero no guarda en la base de datos | 486 clientes con una cita confirmada que no existía |
| 11:05 | Reporte de Marketing sin índice sobre la base de datos **primaria** | Entre 300 y 900 ms más de latencia en todas las plataformas |
| 11:40 / 12:30 | El **proveedor de pagos** se vuelve lento (3 a 8 s) y luego rechaza ~45 % de las autorizaciones | 229 de 412 pagos fallidos (55,6 %) |
| 12:10 | Se desactiva la vinculación cliente-oportunidad del **CRM** | 163 oportunidades sin cliente: los vendedores no veían a sus clientes |

**Ninguna alerta se disparó.** El incidente lo detectó la sucursal Maipú a las 13:20, cuando nueve clientes llegaron con su confirmación en el teléfono y no figuraban en el sistema.

| Indicador de respuesta | Valor |
|---|---|
| MTTD (tiempo hasta detectar) | **3 h 08 min** |
| MTTR (tiempo hasta restablecer) | **4 h 38 min** |
| Alertas automáticas disparadas | **0** |
| Impacto económico directo | **CLP 154.843.440** (≈ USD 163.000), sin contar daño reputacional |

### 2.2 Por qué no se vio: ceguera técnica

La observabilidad existente estaba diseñada **desde la infraestructura**: solo había alarmas de `CPUUtilization > 80 %`. Durante todo el incidente la CPU de EC2 no superó el 46 %, los health checks respondían `200 OK` y el balanceador mostraba todo en verde. Las señales sí existían (las aplicaciones exponían métricas de negocio en `/metrics` y escribían logs JSON con cada agendamiento descartado), pero **nadie las recolectaba, graficaba ni alertaba**.

**Causa raíz:** ausencia de observabilidad orientada al negocio. Las fallas técnicas eran inevitables; que duraran casi cinco horas, no.

### 2.3 Acuerdos e indicadores de nivel de servicio afectados

Niveles de servicio corporativos (post-mortem, sección 2.3), contrastados con los definidos en la EP1:

| SLI | Definición | SLO (09:00 a 19:00) | SLA | EP1 de la autora |
|---|---|---|---|---|
| Disponibilidad técnica | Respuestas no-5xx / respuestas totales | ≥ 99,5 % | ≥ 99,0 % | Igual (99,5 % / 99,0 %) |
| Latencia | p95 del tiempo de respuesta por plataforma | ≤ 2 s | ≤ 3 s | 95 % bajo 400 ms (SLA 90 % bajo 700 ms), medido **por semana** |
| Éxito de negocio | Agendamientos confirmados en BD / solicitados | ≥ 99 % | ≥ 98 % | Igual (99 % / 98 %) |

**Decisión:** se adoptan los niveles corporativos del caso. La latencia de la EP1 era más estricta, pero se evaluaba en ventanas **semanales** para evitar ruido estadístico con bajo volumen. Esa ventana no habría detectado un incidente de horas: el p95 por minuto con umbral de 2 s permite reaccionar dentro del mismo día de campaña.

**Cumplimiento durante el incidente real (post-mortem, ventana 10:00 a 15:00):**

| SLI | SLO | Observado | Resultado |
|---|---|---|---|
| Disponibilidad técnica (todas) | ≥ 99,5 % | 98,6 % (Pagos: 85,9 %) | ❌ Incumplido |
| Latencia p95 Sitio web | ≤ 2 s | 1,9 s | ⚠️ Al límite |
| Latencia p95 Pagos | ≤ 2 s | 7,4 s | ❌ Incumplido |
| Éxito de negocio Agenda | ≥ 99 % | **0 %** entre 10:12 y 14:50 | ❌ Incumplido |

El presupuesto de error mensual de los tres SLO se consumió en un solo día.

### 2.4 Comportamiento anómalo observado en la simulación

El incidente se reprodujo con `simular_incidente.py` el **8 de diciembre de 2026, desde las 11:39:48**, a velocidad ×6 (1 minuto real = 6 minutos del incidente). La solución implementada midió:

| SLI / indicador | Normalidad | Durante la falla | Resultado |
|---|---|---|---|
| Éxito de negocio Agenda (citas guardadas) | 100 % | **0 %** desde las 11:52 | ❌ SLA incumplido |
| Citas fantasma (confirmadas y no guardadas) | 0 | **2.779** (entre 540 y 577 por sucursal) | ❌ |
| Oportunidades con cliente (CRM) | 100 % | ~0 %, con **2.811** oportunidades sin cliente | ❌ |
| Latencia p95 Pagos | ~0,47 s | **~9,6 s** | ❌ SLA de 3 s incumplido |
| Latencia p95 stock / CRM / web | < 0,1 s | ~1 s / ~1 s / ~2 s | ⚠️ Alerta temprana; web al límite del SLO |
| Pagos rechazados o fallidos | ~5 % | **40 a 58 %** | ❌ |
| Disponibilidad técnica de Pagos (sin 5xx) | ~98,8 % | ~99,2 % | ⚠️ **No refleja el problema** (ver hallazgo) |
| CPU de la EC2 | ~10 % | ~15 % | ✅ "Verde": la misma ceguera del incidente real |

**Hallazgos de la simulación:**
- **La disponibilidad técnica no ve las fallas de negocio.** Un pago rechazado responde `402` (error de negocio), no `5xx`. Pagos aparece "disponible" al 99,2 % mientras rechaza casi la mitad de las ventas. Esto confirma que el SLI de éxito de negocio es imprescindible ([Evidencia 25b](evidencias/capturas/ev25b-promql-disponibilidad.png)).
- **Pagos opera bajo el SLA de disponibilidad incluso en normalidad** (~98,8 %), por los errores técnicos propios del proveedor externo (~1 %). La dependencia externa consume todo el presupuesto de error. Recomendación: proveedor de respaldo o reintentos automáticos.
- **La CPU se mantuvo en 10 a 15 %**, lejos del 80 % de la única alarma que existía ([Evidencia 19](evidencias/capturas/ev19-promql-cpu.png)).

---

## 3. Objetivos de la observabilidad

**Objetivo general:** que, si el incidente se repite, **se detecte en minutos y se pueda medir cuánto dinero se está perdiendo**, a un costo de operación justificable ante la gerencia.

| # | Objetivo específico | Meta medible | Acción del post-mortem |
|---|---|---|---|
| O1 | Detectar fallas de negocio, no solo de infraestructura | Alerta a soporte en **< 5 minutos** ante agendamientos descartados (vs. 3 h 08 min) | AC-2, AC-5 |
| O2 | Aislar la causa técnica de cada degradación | Distinguir latencia propia, de la base de datos y del proveedor externo en un solo dashboard | AC-1 |
| O3 | Traducir la falla a pesos en tiempo real | Pérdida estimada en CLP visible minuto a minuto, con los parámetros de la sección 4.2 del post-mortem | AC-3 |
| O4 | Centralizar los logs de las seis plataformas | Un Log Group consultable con trazabilidad por `request_id` | AC-4 |
| O5 | Notificar automáticamente a soporte | Alarmas sobre métricas personalizadas con correo vía Amazon SNS | AC-5 |
| O6 | Atribuir el costo de la observabilidad | 100 % de los recursos etiquetados con la taxonomía FinOps | AC-6 |
| O7 | Justificar la inversión | Proyección anual del costo de observar vs. pérdidas evitables | AC-7 |
---

## 4. Desarrollo de la solución

### 4.1 Arquitectura propuesta y justificación

```
                       EC2 t3.medium · Amazon Linux 2023 · LabInstanceProfile
                 +---------------------------------------------------------------+
 Internet :80 -> | HAProxy :80 :8404                                             |
                 |   web :8081  stock :8082  agenda :8083  crm :8084             |
                 |   pagos :8085  gateway :8086  postgres                        |
                 |        | /metrics                 | /var/log/andysmotors/*.log |
                 |        v                          v                            |
                 |  Prometheus :9090 <-- node_exporter :9100   CloudWatch Agent --+--> CloudWatch Logs
                 |        |                                                      |     /andysmotors/plataformas
                 |        v                                                      |       -> 7 filtros métricos
                 |  Grafana :3000 (Infraestructura · Negocio · Costos y Pérdidas)|       -> namespace AndysMotors
                 |        \--- datasource CloudWatch (volumen de logs) ----------+--> 4 alarmas -> SNS -> correo soporte
                 +---------------------------------------------------------------+     Dashboard AndysMotors-Incidente
```

| Decisión | Justificación |
|---|---|
| **Una sola EC2 t3.medium** con el entorno y el stack de monitoreo | Recomendación del caso: 11 contenedores necesitan 4 GB de RAM (con t3.small la instancia se queda sin memoria). Un solo servidor minimiza costo y complejidad en el Learner Lab. En producción, el monitoreo iría en una instancia aparte para sobrevivir a la caída del entorno observado. |
| **Prometheus + Grafana (open source)** para métricas | Las aplicaciones ya exponían métricas de negocio en `/metrics` en formato Prometheus: recolectarlas no tiene costo de licencia ni de ingesta. PromQL permite calcular percentiles, tasas y la pérdida en pesos en tiempo real. |
| **CloudWatch** para logs, alarmas y notificación | Servicio administrado: la alarma y la notificación a soporte siguen funcionando aunque falle el servidor de monitoreo. Centraliza los logs que antes estaban dispersos en archivos locales. |
| **`network_mode: host`** en el stack de monitoreo | Las seis plataformas publican sus puertos en la EC2; desde la red del host, Prometheus las alcanza como `localhost:<puerto>`. node_exporter necesita ver la red y los procesos reales del host, y Grafana accede a las credenciales del perfil de instancia (IMDSv2) sin ajustes. |
| **Sin credenciales en el código** | El CloudWatch Agent, la AWS CLI y Grafana usan el rol `LabRole` a través de `LabInstanceProfile`. La clave de Grafana vive en un `.env` excluido por `.gitignore`. |

**Archivos de la solución (todos comentados):**

| Archivo | Contenido |
|---|---|
| [`monitoreo/docker-compose.yml`](monitoreo/docker-compose.yml) | Prometheus, node_exporter y Grafana, con rotación de datos (15 días o 2 GB) |
| [`monitoreo/prometheus/prometheus.yml`](monitoreo/prometheus/prometheus.yml) | 9 targets: Prometheus, node_exporter, HAProxy y las 6 plataformas, con labels de plataforma y criticidad |
| [`monitoreo/grafana/provisioning/datasources/datasources.yml`](monitoreo/grafana/provisioning/datasources/datasources.yml) | Datasources Prometheus y CloudWatch como código |
| [`grafana/dashboards/`](grafana/dashboards/) | Los 3 dashboards exportados en JSON |
| [`promql/consultas.md`](promql/consultas.md) | Todas las consultas PromQL documentadas |
| [`cloudwatch/`](cloudwatch/) | Configuración del agente, filtros métricos, SNS, alarmas, consultas de Logs Insights y dashboard unificado ([explicación](cloudwatch/README.md)) |
| [`finops/tags.sh`](finops/tags.sh) | Aplicación de la taxonomía FinOps |
| [`scripts/tiempos_deteccion.py`](scripts/tiempos_deteccion.py) | Cálculo del tiempo de detección por falla a partir de la bitácora |

### 4.2 Métricas de infraestructura: exporters y Prometheus

Infraestructura base: [Evidencia 1](evidencias/capturas/ev01-security-group.png) (grupo de seguridad, con Grafana y Prometheus abiertos solo para la IP de la autora), [Evidencia 2](evidencias/capturas/ev02-instancia-ec2.png) (instancia t3.medium con LabRole) y [Evidencia 3](evidencias/capturas/ev03-contenedores-logs.png) (entorno del caso en estado healthy).

- **node_exporter** entrega CPU, memoria, disco y red **directamente desde la EC2**: monta la raíz del host en solo lectura y usa `pid: host`.
- **Prometheus** recolecta las plataformas cada **10 s** (métricas de negocio, para acortar el MTTD) y la infraestructura cada **15 s**. Los 9 targets quedaron en estado UP: [Evidencia 4](evidencias/capturas/ev04-prometheus-targets.png).
- **Grafana** carga sus datasources por provisioning, sin configuración manual: [Evidencia 5](evidencias/capturas/ev05-grafana-datasources.png).

**Consultas PromQL orientadas a fallas de infraestructura** (cada una aísla una falla distinta):

| # | Consulta | Falla que aísla | Evidencia |
|---|---|---|---|
| Q1 | `histogram_quantile(0.95, sum by (servicio, le) (rate(http_request_duration_seconds_bucket{route!~"/metrics\|/health"}[1m])))` | `db_lenta` y `gateway_lento`: latencia p95 por plataforma | [Ev. 21](evidencias/capturas/ev21-promql-latencia.png) |
| Q2 | `histogram_quantile(0.95, sum by (le) (rate(dependencia_request_duration_seconds_bucket{servicio="pagos", destino="gateway-externo"}[1m])))` | `gateway_lento`: separa "Pagos está lento" de "el proveedor está lento" | [Ev. 23](evidencias/capturas/ev23-promql-proveedor.png) |
| Q3 | `100 * sum(rate(pagos_total{resultado=~"rechazado\|error"}[2m])) / sum(rate(pagos_total[2m]))` | `gateway_rechazos`: tasa de pagos fallidos (normal ~5 %) | [Ev. 25](evidencias/capturas/ev25-promql-pagos-rechazados.png) |
| Q4 | Disponibilidad sin 5xx por plataforma, ventana de 30 min | SLI de disponibilidad (ver hallazgo 2.4) | [Ev. 25b](evidencias/capturas/ev25b-promql-disponibilidad.png) |
| Q5 | `100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[1m])))` | Contraste: la CPU **no** detecta las fallas | [Ev. 19](evidencias/capturas/ev19-promql-cpu.png) |

**Optimización:** `sum by (servicio, le)` agrega antes de calcular el percentil, conservando solo el label `le` que necesita `histogram_quantile`. Se excluyen `/metrics` y `/health` para no medir el propio scrape ni los health checks.

### 4.3 Los tres dashboards de Grafana

Cada dashboard tiene **al menos 6 paneles de distintos tipos** (Stat, Time series, Gauge, Bar gauge, Pie chart y Text), títulos claros, ejes con unidades y **semaforización basada en los SLO/SLA**.

**Umbrales de alerta y su fundamento:**

| Indicador | 🟢 Verde | 🟡 Amarillo / 🟠 Naranjo | 🔴 Rojo | Fundamento |
|---|---|---|---|---|
| Citas realmente guardadas (%) | ≥ 99 | 98 a 99 | < 98 | SLO 99 % y SLA 98 % de éxito de negocio |
| Oportunidades con cliente (%) | ≥ 99 | 98 a 99 | < 98 | Mismo criterio aplicado al CRM |
| Disponibilidad sin 5xx (%) | ≥ 99,5 | 99 a 99,5 | < 99 | SLO 99,5 % y SLA 99 % |
| Latencia p95 (s) | < 0,5 | 0,5 a 2 / 2 a 3 | > 3 | SLO 2 s y SLA 3 s; 0,5 s es alerta temprana (lo normal es ~30 ms) |
| Pagos rechazados o fallidos (%) | < 4 | 4 a 10 | > 10 | Tasa normal del proveedor (4 %); 10 % es 2,5 veces lo normal |
| CPU y memoria de la EC2 (%) | < 70 | 70 a 85 | > 85 | Capacidad de una instancia t3; antes solo existía CPU > 80 % |
| Pérdida acumulada (millones CLP) | 0 | > 0 | > 1,332 | Rojo al superar el margen bruto de una venta |

| Dashboard | Audiencia y lenguaje | Pregunta que responde | Paneles principales |
|---|---|---|---|
| **Infraestructura** | Equipo técnico, jerga técnica | ¿Qué componente o dependencia se degradó? | Targets caídos, latencia p95 por plataforma, latencia del proveedor, disponibilidad, CPU, memoria, respuestas 4xx/5xx |
| **Negocio** | Gerencia comercial, lenguaje ejecutivo | ¿Se concretan las citas, oportunidades y pagos? | ¿Se están guardando las citas que confirmamos?, citas pedidas vs. guardadas, clientes con cita fantasma por sucursal, ¿los vendedores ven a sus clientes?, resultado de los pagos, dinero cobrado por minuto |
| **Costos y Pérdidas** | Gerencia general y finanzas | ¿Cuánto perdemos ahora y cuánto cuesta evitarlo? | Pérdida acumulada, ritmo de pérdida por origen, pérdida por origen, costo de observar, cuántas veces la pérdida supera el costo, volumen de logs en AWS, supuestos del cálculo |

**Valorización de las pérdidas** (parámetros de la sección 4.2 del post-mortem; margen CLP 1.332.000 × conversión):
- Cita no guardada: × 21 % = **CLP 279.720**
- Oportunidad sin cliente: × 14 % = **CLP 186.480**
- Pago fallido sobre la línea base: × 85 % × 22 % de abandono = **CLP 1.132.200 × 0,22**

> **Ajuste por calibración:** la línea base de pagos fallidos se fijó en **5 %** y no en el 4 % del post-mortem. En el laboratorio el proveedor simulado tiene siempre ~4 % de rechazos más ~1 % de errores técnicos; con 4 %, el dashboard acumulaba millones de pérdida sin ningún incidente. La pérdida mostrada es **bruta** (antes del recontacto, que en el incidente real recuperó el 44 % de las citas).

Línea base en operación normal: [Infraestructura](evidencias/capturas/ev12-infra-normal.png) · [Negocio](evidencias/capturas/ev13-negocio-normal.png) · [Costos y Pérdidas](evidencias/capturas/ev14-costos-normal.png).

### 4.4 Instrumentación y logs centralizados en CloudWatch

- **CloudWatch Agent** ([configuración](cloudwatch/amazon-cloudwatch-agent.json)) envía los seis logs JSON de `/var/log/andysmotors/` al Log Group **`/andysmotors/plataformas`**, con un stream por plataforma y **retención de 14 días**: [Evidencia 6](evidencias/capturas/ev06-log-group-streams.png).
- **Instrumentación sin modificar el código:** 7 **filtros métricos** convierten eventos de log en **métricas personalizadas** del namespace `AndysMotors`: [Evidencia 7](evidencias/capturas/ev07-filtros-metricos.png).

| Métrica personalizada | Evento de log que la genera |
|---|---|
| `AgendamientosDescartados` | `"agendamiento descartado sin persistir"` |
| `OportunidadesSinCliente` | `"oportunidad creada sin cliente asociado"` |
| `PagosProcesados` / `PagosRechazados` / `PagosFallidos` | Peticiones a `/api/pagos` con status 201 / 402 / 502 |
| `PagosLentos` | Cobros con `duracion_ms > 2000` (SLO de latencia) |
| `ErroresDependencias` | Timeouts y errores al llamar a otras plataformas o al proveedor |

- **Dashboard unificado `AndysMotors-Incidente`**, construido desde los logs procesados: estado de las alarmas, clientes afectados por minuto, tasa de pagos fallidos, cobros lentos, CPU de la EC2 como contraste, agendamientos perdidos por sucursal (Logs Insights), latencia de pagos calculada desde logs y tabla de errores con `request_id`. Durante el incidente: [Evidencia 27](evidencias/capturas/ev27-cloudwatch-durante.png). Rango completo: [Evidencia 35](evidencias/capturas/ev35-cloudwatch-completo.png).

**Trazabilidad de la métrica personalizada (un mismo evento, de punta a punta):**

| Paso | Dónde | Evidencia |
|---|---|---|
| 1. El evento nace | `agenda.log` en la EC2: `request_id f07ffc47-…`, cliente Antonia Araya, sucursal Providencia | [Ev. 30](evidencias/capturas/ev30-traza-log-ec2.png) |
| 2. Se centraliza | CloudWatch Logs, stream `agenda`, mismo `request_id` | [Ev. 31](evidencias/capturas/ev31-traza-cloudwatch-logs.png) |
| 3. Se analiza | Logs Insights: agendamientos perdidos por sucursal | [Ev. 32](evidencias/capturas/ev32-traza-logs-insights.png) |
| 4. Se convierte en métrica | Filtro métrico → `AndysMotors/AgendamientosDescartados` | [Ev. 33](evidencias/capturas/ev33-traza-metrica.png) |
| 5. Dispara la alarma | Historial: OK → ALARM a las 11:52, acción SNS ejecutada | [Ev. 34](evidencias/capturas/ev34-traza-historial-alarma.png) |
| 6. Notifica a soporte | Correo automático de SNS | [Ev. 17](evidencias/capturas/ev17-correo-sns.png) |

### 4.5 Alarmas y notificaciones

Tópico SNS **`andys-soporte-alertas`** con suscripción por correo confirmada ([Evidencia 8](evidencias/capturas/ev08-sns-confirmado.png)), probado antes de simular ([Evidencia 9](evidencias/capturas/ev09-correo-prueba.png) y [Evidencia 10b](evidencias/capturas/ev10b-historial-prueba-alarma.png)). Cuatro alarmas ligadas a las métricas personalizadas, que notifican al entrar en ALARM **y** al volver a OK ([Evidencia 10](evidencias/capturas/ev10-alarmas.png)):

| Alarma | Condición | Justificación del umbral |
|---|---|---|
| `andys-agenda-agendamientos-descartados` (**crítica, AC-5**) | Sum ≥ 1 en 1 minuto | En normalidad el valor es 0: **un solo** descarte es un cliente con una cita que no existe. Tolerancia cero. |
| `andys-crm-oportunidades-sin-cliente` | Sum ≥ 1 en 1 minuto | Mismo criterio: en normalidad es 0 |
| `andys-pagos-lentos` | ≥ 3 cobros sobre 2 s en 1 minuto | SLO de latencia p95 ≤ 2 s; 3 eventos con bajo volumen indican degradación y no un caso aislado |
| `andys-pagos-tasa-fallo` (metric math) | `100*(rechazados+fallidos)/procesados` > 15 % en 2 ventanas de 2 minutos | Normal 4 a 5 %. **Ajustada tras el ensayo** (ver abajo) |

> **Lección del ensayo:** con el umbral inicial (> 10 % en ventanas de 1 minuto), la alarma de pagos se disparó **sin falla activa**: con pocos pagos por minuto, 2 rechazos al azar ya superan el 10 %. Se subió a 15 % sostenido en ventanas de 2 minutos, para evitar la **fatiga de alertas**. El panel de Grafana sigue marcando rojo sobre 10 % como aviso visual temprano; la alarma que notifica a soporte exige la condición sostenida.

Durante la simulación: alarma de agenda en ALARM ([Evidencia 16](evidencias/capturas/ev16-alarma-agenda.png)) y el ciclo completo de correos ALARM → OK de las cuatro alarmas ([Evidencia 29](evidencias/capturas/ev29-correos-alarm-ok.png)).

### 4.6 Tiempos de detección: la solución vs. el post-mortem

Calculados con [`scripts/tiempos_deteccion.py`](scripts/tiempos_deteccion.py), que cruza la [bitácora de la simulación](evidencias/bitacora/) con Prometheus y el historial de alarmas ([Evidencia 39](evidencias/capturas/ev39-tiempos-deteccion.png); tabla en [`evidencias/tiempos_deteccion.md`](evidencias/tiempos_deteccion.md)). Equivalencia: tiempo real × 6.

| Falla | Encendida | Grafana (real → incidente) | Alarma + correo SNS (real → incidente) | Post-mortem |
|---|---|---|---|---|
| `agenda_silenciosa` | 11:51:48 | 5 s → **~30 s** | 45 s → **~4,5 min** | **188 min** |
| `db_lenta` | 12:00:38 | 10 s → **~1 min** | sin alarma: se ve en Grafana | 135 min |
| `gateway_lento` | 12:06:28 | 20 s → **~2 min** | 43 s → **~4,3 min** | 100 min |
| `crm_huerfano` | 12:11:28 | 5 s → **~30 s** | 39 s → **~3,9 min** | 70 min |
| `gateway_rechazos` | 12:14:48 | 30 s → **~3 min** | 238 s → **~24 min** | 50 min |

La falla más costosa (agenda) se habría notificado a soporte en **~4,5 minutos en lugar de 3 h 08 min: 42 veces más rápido**. Las cinco fallas se ven en Grafana en **3 minutos o menos**.

### 4.7 Estrategia FinOps

**Taxonomía de etiquetas** (diseñada en la EP4):

| Clave | Tipo | Pregunta que responde | Valor aplicado |
|---|---|---|---|
| `Entorno` | Obligatoria | ¿Dónde corre? | Laboratorio |
| `Responsable` | Obligatoria | ¿A quién se llama ante un incidente o un costo? | alexandra-avila |
| `CentroDeCostos` | Obligatoria | ¿Qué área paga? | CC-4100-TI |
| `Proyecto` | Obligatoria | ¿Para qué iniciativa existe? | AndysMotors-Observabilidad |
| `Plataforma` | Propia, obligatoria | ¿Qué sistema del negocio soporta? | Compartida, Agenda, CRM o Pagos según el recurso |
| `Sucursal` | Propia, opcional | ¿Qué sucursal origina el gasto? | Central |

Aplicada con [`finops/tags.sh`](finops/tags.sh) a los **10 recursos** desplegados: instancia, volumen EBS, interfaz de red, grupo de seguridad, Log Group, tópico SNS y las 4 alarmas ([Evidencia 11](evidencias/capturas/ev11-tags-recursos.png) y [detalle](evidencias/capturas/ev11a-tags-detalle.png)).

**Limitaciones del Learner Lab (documentadas):** Tag Editor y Resource Explorer están denegados por una política de control de servicio, por lo que la verificación se hizo con la API de etiquetado. La activación de las etiquetas de asignación de costos se administra desde la cuenta pagadora de la organización ([Evidencia 11b](evidencias/capturas/ev11b-cost-allocation-denegado.png)). Los dashboards de CloudWatch y los filtros métricos no admiten etiquetas: se identifican por el prefijo `AndysMotors`.

**Optimizaciones de costo aplicadas:**
- El agente **descarta en origen** las líneas de `/metrics` y `/health` (cada scrape y cada health check genera una línea sin valor de negocio).
- **Retención de 14 días** en el Log Group (un grupo que nunca expira acumula costo sin límite).
- **Sin duplicar métricas de host en CloudWatch:** node_exporter ya las entrega gratis a Prometheus (cada métrica personalizada cuesta USD 0,30 al mes).
- No se usa la clase de logs *Infrequent Access* (mitad de precio), porque no admite filtros métricos y la alarma de negocio depende de ellos.

**Proyección financiera** (us-east-1, con el volumen de logs **medido**: 42.030.657 bytes en 3 horas ≈ **10,1 GB al mes**, [Evidencia 40](evidencias/capturas/ev40-costo-logs.png)):

| Componente | Cálculo | USD/mes |
|---|---|---|
| EC2 t3.medium | 0,0416 × 730 h | 30,37 |
| EBS 20 GB gp3 | 20 × 0,08 | 1,60 |
| Ingesta de logs | 10,1 GB × 0,50 | 5,05 |
| Almacenamiento de logs (14 días) | ~4,7 GB × 0,03 | 0,14 |
| Métricas personalizadas | 7 × 0,30 | 2,10 |
| Alarmas | 6 métricas evaluadas × 0,10 | 0,60 |
| Dashboard de CloudWatch | 1 × 3,00 | 3,00 |
| **Total** | | **≈ USD 42,9/mes ≈ CLP 40.700/mes** |
| **Anual** | | **≈ USD 515 ≈ CLP 489.000** |

**Relación costo-beneficio:**

| Concepto | Valor |
|---|---|
| Impacto directo del incidente INC-2026-1114 | **CLP 154.843.440** |
| Costo anual de la observabilidad propuesta | **CLP ~489.000** |
| Un solo incidente equivale a | **más de 300 años** de la plataforma de observabilidad |
| Pérdida promedio por minuto de incidente (154,8 M ÷ 278 min) | **~CLP 557.000 por minuto** |
| Costo de observar por hora | **~CLP 56 por hora** |

**Estimación de la pérdida evitable** (supuesto simplificador: pérdida proporcional a la duración): con detección en ~5 minutos y las mitigaciones aplicadas en 75 minutos (como ocurrió una vez declarado el Nivel 1), la ventana de impacto habría sido de ~80 minutos en lugar de 278. La pérdida habría bajado a ~CLP 44,6 millones: **~CLP 110 millones evitados en un solo incidente**, más de 200 veces el costo anual de la solución.

---

## Evidencias dinámicas

Grabadas en tiempo real durante la simulación oficial (8 de diciembre de 2026, 11:39:48 a 12:41:40).

### Negocio: la falla de agenda (11:52)
Las citas realmente guardadas caen al 0 % y el indicador pasa a rojo, mientras los clientes siguen pidiendo citas.

![Evidencia 15 · Negocio: falla de agenda](evidencias/gifs/ev15-negocio-agenda.gif)

### Costos y Pérdidas: la pérdida crece en tiempo real
![Evidencia 18 · Costos y Pérdidas: la pérdida sube](evidencias/gifs/ev18-costos-perdida.gif)

### Infraestructura: base de datos lenta (12:00)
La latencia p95 de stock y CRM pasa a amarillo; la CPU no cambia.

![Evidencia 20 · Infraestructura: db_lenta](evidencias/gifs/ev20-infra-db-lenta.gif)

### Infraestructura: proveedor de pagos lento (12:06)
La latencia del proveedor externo supera los 2 s y pasa a rojo.

![Evidencia 22 · Infraestructura: gateway_lento](evidencias/gifs/ev22-infra-gateway-lento.gif)

### Negocio: CRM sin clientes y pagos rechazados (12:11 y 12:15)
![Evidencia 24 · Negocio: CRM y pagos](evidencias/gifs/ev24-negocio-crm-pagos.gif)

### Costos y Pérdidas a las 13:20 simuladas: la hora en que el incidente real recién se detectó
![Evidencia 26 · Costos y Pérdidas en el hito de detección](evidencias/gifs/ev26-costos-hito-1320.gif)

### Recuperación: "¿Los vendedores ven a sus clientes?" vuelve de rojo a verde
![Evidencia 28 · Negocio: recuperación](evidencias/gifs/ev28-negocio-recuperacion.gif)

### Vista completa del incidente, con los eventos de la bitácora marcados
| Infraestructura | Negocio | Costos y Pérdidas |
|---|---|---|
| ![Evidencia 36](evidencias/capturas/ev36-infra-completo.png) | ![Evidencia 37](evidencias/capturas/ev37-negocio-completo.png) | ![Evidencia 38](evidencias/capturas/ev38-costos-completo.png) |

---

## 5. Conclusiones

1. **El problema de Andys Motors no era la falta de datos, sino la falta de observabilidad orientada al negocio.** Las aplicaciones ya emitían las señales correctas; nadie las recolectaba. La simulación lo confirmó: con 2.779 citas fantasma y casi la mitad de los pagos rechazados, la CPU seguía en 15 % y la disponibilidad técnica de Pagos marcaba 99,2 %. Un sistema "disponible" no es un negocio funcionando.

2. **La arquitectura propuesta elimina la ceguera técnica con tres capas complementarias.** Infraestructura dice *qué componente* falla y *por qué* (base de datos o proveedor externo). Negocio dice *si los clientes están siendo atendidos*. Costos y Pérdidas dice *cuánto cuesta cada minuto*, en el idioma de la gerencia. Ninguna capa por separado habría bastado.

3. **La detección pasa de horas a minutos.** La falla más costosa se habría notificado a soporte en ~4,5 minutos en lugar de 3 h 08 min, y todas las fallas fueron visibles en Grafana en 3 minutos o menos. El aviso ya no lo da un cliente en el mesón de una sucursal.

4. **La trazabilidad completa permite pasar de la alarma a la causa sin adivinar.** Un mismo `request_id` se sigue desde el archivo de log de la EC2 hasta el correo de soporte, pasando por CloudWatch Logs, Logs Insights, la métrica personalizada y la alarma.

5. **Las alarmas deben calibrarse con datos reales.** El ensayo reveló un falso positivo en la alarma de pagos y una línea base distinta a la del post-mortem. Ajustarlos antes de producción es la diferencia entre una alarma que se atiende y una que se ignora.

6. **La inversión se justifica con holgura.** La plataforma cuesta ~CLP 489.000 al año; un solo incidente costó CLP 154,8 millones, y la detección temprana habría evitado ~CLP 110 millones. La observabilidad no es un gasto técnico: es un seguro de bajo costo sobre los ingresos de la empresa.

**Recomendaciones complementarias:** separar el stack de monitoreo en su propia instancia, agregar un proveedor de pagos de respaldo o reintentos automáticos, y ejecutar las acciones de proceso del post-mortem: no desplegar en días de campaña (AC-8), mover los reportes a una réplica de lectura (AC-9) y probar la persistencia real en cada despliegue (AC-10).

---

### Repositorio público

![Evidencia 41 · Repositorio público](evidencias/capturas/ev41-repo-publico.png)