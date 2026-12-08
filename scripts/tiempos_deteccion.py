#!/usr/bin/env python3
"""Calcula cuanto tardo la solucion en detectar cada falla del incidente simulado.

Cruza la bitacora de simular_incidente.py con:
  1. Prometheus: primer instante en que la senal de cada falla cruza su umbral
     (el mismo umbral que pinta de color el panel de Grafana).
  2. CloudWatch: primer paso de OK a ALARM de la alarma ligada a esa falla
     (el momento en que SNS envia el correo a soporte).

Uso, en la EC2 (Prometheus en localhost:9090 y el perfil LabInstanceProfile):
    python3 scripts/tiempos_deteccion.py evidencias/bitacora/bitacora_incidente_XXXX.csv --velocidad 6

Solo usa la libreria estandar de Python y la AWS CLI ya instalada.
"""

import argparse
import csv
import json
import subprocess
import sys
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone

PROMETHEUS = "http://localhost:9090"
DETECCION_POST_MORTEM = 13 * 60 + 20  # 13:20, reclamo de la sucursal Maipu (seccion 3)
VENTANA = timedelta(minutes=20)  # cuanto se busca despues de encender cada falla

# escenario -> (consulta PromQL, operador, umbral, descripcion del umbral)
SENALES = {
    "agenda_silenciosa": (
        "100 * sum(increase(agendamientos_confirmados_total[2m]))"
        " / sum(increase(agendamientos_solicitados_total[2m]))",
        "<", 99, "citas guardadas < 99 % (SLO)"),
    "db_lenta": (
        'max(histogram_quantile(0.95, sum by (servicio, le) (rate('
        'http_request_duration_seconds_bucket{servicio=~"stock|crm",route!~"/metrics|/health"}[1m]))))',
        ">", 0.5, "p95 stock/crm > 0,5 s (alerta temprana)"),
    "gateway_lento": (
        'histogram_quantile(0.95, sum by (le) (rate('
        'dependencia_request_duration_seconds_bucket{servicio="pagos",destino="gateway-externo"}[1m])))',
        ">", 2, "p95 proveedor > 2 s (SLO)"),
    "crm_huerfano": (
        "100 * sum(increase(oportunidades_vinculadas_total[2m]))"
        " / sum(increase(oportunidades_creadas_total[2m]))",
        "<", 99, "oportunidades con cliente < 99 %"),
    "gateway_rechazos": (
        '100 * sum(rate(pagos_total{resultado="rechazado"}[2m])) / sum(rate(pagos_total[2m]))',
        ">", 10, "rechazos > 10 % (normal 4 %)"),
}

ALARMAS = {
    "agenda_silenciosa": "andys-agenda-agendamientos-descartados",
    "crm_huerfano": "andys-crm-oportunidades-sin-cliente",
    "gateway_lento": "andys-pagos-lentos",
    "gateway_rechazos": "andys-pagos-tasa-fallo",
}


def deteccion_prometheus(consulta, operador, umbral, desde, hasta):
    """Segundos entre 'desde' y el primer punto que cruza el umbral, o None."""
    parametros = urllib.parse.urlencode({
        "query": consulta, "start": desde.timestamp(), "end": hasta.timestamp(), "step": "5",
    })
    with urllib.request.urlopen(f"{PROMETHEUS}/api/v1/query_range?{parametros}", timeout=30) as resp:
        datos = json.load(resp)
    candidatos = []
    for serie in datos.get("data", {}).get("result", []):
        for marca, valor in serie["values"]:
            v = float(valor)
            if v != v:  # NaN: sin trafico en la ventana
                continue
            if (operador == "<" and v < umbral) or (operador == ">" and v > umbral):
                candidatos.append(float(marca))
                break
    return min(candidatos) - desde.timestamp() if candidatos else None


def deteccion_alarma(nombre, desde, hasta):
    """Segundos entre 'desde' y la primera transicion a ALARM, o None."""
    comando = [
        "aws", "cloudwatch", "describe-alarm-history", "--alarm-name", nombre,
        "--history-item-type", "StateUpdate",
        "--start-date", desde.isoformat(), "--end-date", hasta.isoformat(), "--output", "json",
    ]
    salida = subprocess.run(comando, capture_output=True, text=True)
    if salida.returncode != 0:
        print(f"  aviso: no se pudo leer el historial de {nombre}: {salida.stderr.strip()}", file=sys.stderr)
        return None
    tiempos = []
    for item in json.loads(salida.stdout).get("AlarmHistoryItems", []):
        if "to ALARM" in item.get("HistorySummary", ""):
            momento = datetime.fromisoformat(item["Timestamp"].replace("Z", "+00:00"))
            if momento >= desde:
                tiempos.append(momento)
    return (min(tiempos) - desde).total_seconds() if tiempos else None


def texto(segundos, velocidad):
    if segundos is None:
        return "sin deteccion", "-"
    real = f"{segundos:.0f} s ({segundos / 60:.1f} min)"
    incidente = f"{segundos * velocidad / 60:.0f} min"
    return real, incidente


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("bitacora", help="CSV generado por simular_incidente.py")
    parser.add_argument("--velocidad", type=float, default=6.0, help="La misma usada en la simulacion")
    parser.add_argument("--salida", default="tiempos_deteccion.md", help="Archivo Markdown de resultado")
    args = parser.parse_args()

    with open(args.bitacora, encoding="utf-8") as archivo:
        eventos = [f for f in csv.DictReader(archivo) if f["tipo"] == "escenario" and f["accion"] == "ON"]

    ahora = datetime.now(timezone.utc)
    filas = [
        "| Falla (hora simulada) | Encendida (hora real) | Umbral | Grafana / Prometheus | Alarma CloudWatch + SNS"
        " | Equivalente en el incidente real | Post-mortem |",
        "|---|---|---|---|---|---|---|",
    ]
    for evento in eventos:
        escenario = evento["escenario"]
        desde = datetime.strptime(evento["hora_real_utc"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        hasta = min(desde + VENTANA, ahora)
        consulta, operador, umbral, regla = SENALES[escenario]
        prom = deteccion_prometheus(consulta, operador, umbral, desde, hasta)
        alarma = deteccion_alarma(ALARMAS[escenario], desde, hasta) if escenario in ALARMAS else None
        prom_txt, prom_inc = texto(prom, args.velocidad)
        if escenario not in ALARMAS:
            alarma_txt = "sin alarma CW (se ve en Grafana)"
        else:
            alarma_txt = texto(alarma, args.velocidad)[0] if alarma is not None else "ya en ALARM o sin transicion"
        h, m = (int(x) for x in evento["hora_incidente"].split(":"))
        post_mortem = DETECCION_POST_MORTEM - (h * 60 + m)
        filas.append(
            f"| {escenario} ({evento['hora_incidente']}) | {evento['hora_real_local'][11:]} | {regla} | {prom_txt}"
            f" | {alarma_txt} | {prom_inc} | {post_mortem} min (detectada a las 13:20) |"
        )

    resultado = "\n".join(filas)
    print(resultado)
    with open(args.salida, "w", encoding="utf-8") as archivo:
        archivo.write(resultado + "\n")
    print(f"\nTabla guardada en {args.salida}")


if __name__ == "__main__":
    main()
