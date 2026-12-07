#!/usr/bin/env bash
# =====================================================================
# 02_sns.sh - Canal de notificacion a soporte (Amazon SNS)
# Crea el topico y suscribe el correo de soporte. Hay que CONFIRMAR la
# suscripcion desde el correo recibido antes de simular el incidente.
# Uso (en la EC2):  bash cloudwatch/02_sns.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"
: "${TOPIC_NAME:?}" "${EMAIL_SOPORTE:?Falta EMAIL_SOPORTE en ~/vars.sh}"

# create-topic es idempotente: si ya existe, devuelve el mismo ARN
TOPIC_ARN=$(aws sns create-topic --name "$TOPIC_NAME" --query TopicArn --output text)
echo "Topico: $TOPIC_ARN"

aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email \
  --notification-endpoint "$EMAIL_SOPORTE" --query SubscriptionArn --output text

# Se guarda el ARN en ~/vars.sh para los scripts siguientes
grep -q '^export TOPIC_ARN=' "$HOME/vars.sh" || echo "export TOPIC_ARN=$TOPIC_ARN" >> "$HOME/vars.sh"
echo "Revisa el correo $EMAIL_SOPORTE y haz clic en 'Confirm subscription'."
