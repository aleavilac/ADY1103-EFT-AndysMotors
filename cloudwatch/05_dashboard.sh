#!/usr/bin/env bash
# =====================================================================
# 05_dashboard.sh - Publica el dashboard unificado de CloudWatch (AC-4)
# Reemplaza region, cuenta e instancia en la plantilla y la publica.
# Uso (en la EC2, desde la raiz del repo):  bash cloudwatch/05_dashboard.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"
: "${ACCOUNT_ID:?}" "${INSTANCE_ID:?}" "${AWS_REGION:?}"

DIR="$(cd "$(dirname "$0")" && pwd)"
sed -e "s/__REGION__/$AWS_REGION/g" \
    -e "s/__ACCOUNT__/$ACCOUNT_ID/g" \
    -e "s/__INSTANCE__/$INSTANCE_ID/g" \
    "$DIR/dashboard-unificado.json" > /tmp/dashboard.json

aws cloudwatch put-dashboard --dashboard-name AndysMotors-Incidente \
  --dashboard-body file:///tmp/dashboard.json
echo "Abre: https://$AWS_REGION.console.aws.amazon.com/cloudwatch/home?region=$AWS_REGION#dashboards/dashboard/AndysMotors-Incidente"
