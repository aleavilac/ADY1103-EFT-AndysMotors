#!/usr/bin/env bash
# =====================================================================
# tags.sh - Taxonomia FinOps de la EP4 aplicada a los recursos del EFT (AC-6)
# Claves: Entorno, Responsable, CentroDeCostos, Proyecto (obligatorias de la
# pauta), Plataforma (propia, obligatoria) y Sucursal (propia, opcional).
# Uso (en la EC2):  bash finops/tags.sh
# =====================================================================
set -euo pipefail
source "$HOME/vars.sh"
: "${INSTANCE_ID:?}" "${TOPIC_ARN:?}" "${LOG_GROUP:?}" "${ACCOUNT_ID:?}"

BASE=(Key=Entorno,Value=Laboratorio Key=Responsable,Value=alexandra-avila
      Key=CentroDeCostos,Value=CC-4100-TI Key=Proyecto,Value=AndysMotors-Observabilidad
      Key=Sucursal,Value=Central)

# --- 1. EC2: instancia, volumenes EBS, interfaz de red y grupo de seguridad
VOLS=$(aws ec2 describe-volumes --filters "Name=attachment.instance-id,Values=$INSTANCE_ID" \
  --query 'Volumes[].VolumeId' --output text)
ENIS=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].NetworkInterfaces[].NetworkInterfaceId' --output text)
SGS=$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text)
# shellcheck disable=SC2086  # se separan a proposito en varios IDs
aws ec2 create-tags --resources "$INSTANCE_ID" $VOLS $ENIS $SGS \
  --tags "${BASE[@]}" Key=Plataforma,Value=Compartida
echo "OK  EC2: $INSTANCE_ID $VOLS $ENIS $SGS"

# --- 2. Log Group de CloudWatch Logs (formato clave=valor)
aws logs tag-log-group --log-group-name "$LOG_GROUP" --tags \
  Entorno=Laboratorio,Responsable=alexandra-avila,CentroDeCostos=CC-4100-TI,Proyecto=AndysMotors-Observabilidad,Plataforma=Compartida,Sucursal=Central
echo "OK  Log Group: $LOG_GROUP"

# --- 3. Topico SNS
aws sns tag-resource --resource-arn "$TOPIC_ARN" --tags "${BASE[@]}" Key=Plataforma,Value=Compartida
echo "OK  SNS: $TOPIC_ARN"

# --- 4. Alarmas (ya se etiquetaron al crearlas; se re-aplica por si se editaron en la consola)
for A in $(aws cloudwatch describe-alarms --alarm-name-prefix andys- --query 'MetricAlarms[].AlarmArn' --output text); do
  aws cloudwatch tag-resource --resource-arn "$A" --tags "${BASE[@]}"
  echo "OK  Alarma: ${A##*:}"
done

# Limitacion documentada: los dashboards de CloudWatch y los filtros metricos
# no admiten etiquetas; se identifican por la convencion de nombres AndysMotors-*.

echo
echo "Recursos con Proyecto=AndysMotors-Observabilidad:"
aws resourcegroupstaggingapi get-resources \
  --tag-filters Key=Proyecto,Values=AndysMotors-Observabilidad \
  --query 'ResourceTagMappingList[].ResourceARN' --output table
