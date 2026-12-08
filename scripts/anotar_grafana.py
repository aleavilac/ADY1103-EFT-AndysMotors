#!/usr/bin/env python3
"""Marca en Grafana los eventos de la bitacora como anotaciones (lineas verticales).

Se ejecuta DESPUES de la simulacion, solo para las capturas finales: asi cada
grafico muestra cuando se encendio cada falla y cuanto tardo el panel en
reaccionar. Las anotaciones llevan el tag "bitacora" y son una referencia de
laboratorio, no una fuente de alerta.

Uso, en la EC2:
    export GRAFANA_ADMIN_PASSWORD=...   # la misma del archivo monitoreo/.env
    python3 scripts/anotar_grafana.py evidencias/bitacora/bitacora_incidente_XXXX.csv
"""

import base64
import csv
import json
import os
import sys
import urllib.request
from datetime import datetime, timezone

GRAFANA = "http://localhost:3000"


def main():
    if len(sys.argv) != 2:
        sys.exit("Uso: python3 scripts/anotar_grafana.py <bitacora.csv>")
    clave = os.environ.get("GRAFANA_ADMIN_PASSWORD")
    if not clave:
        sys.exit("Define GRAFANA_ADMIN_PASSWORD (la misma de monitoreo/.env)")
    credencial = base64.b64encode(f"admin:{clave}".encode()).decode()

    with open(sys.argv[1], encoding="utf-8") as archivo:
        for fila in csv.DictReader(archivo):
            if fila["tipo"] not in ("escenario", "hito"):
                continue
            momento = datetime.strptime(fila["hora_real_utc"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
            titulo = f"{fila['hora_incidente']} {fila['escenario']} {fila['accion']}".strip()
            cuerpo = {
                "time": int(momento.timestamp() * 1000),
                "tags": ["bitacora", fila["escenario"] or "hito"],
                "text": f"{titulo}: {fila['descripcion']}",
            }
            peticion = urllib.request.Request(
                f"{GRAFANA}/api/annotations", data=json.dumps(cuerpo).encode(), method="POST",
                headers={"Content-Type": "application/json", "Authorization": f"Basic {credencial}"},
            )
            with urllib.request.urlopen(peticion, timeout=10) as resp:
                print(resp.status, titulo)


if __name__ == "__main__":
    main()
