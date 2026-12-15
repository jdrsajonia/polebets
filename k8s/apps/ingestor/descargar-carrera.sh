#!/usr/bin/env bash
# Descarga una carrera de OpenF1 en el cluster, sin Docker.
#
# El Ingestor es la única réplica con salida a Internet y la única que escribe
# en Mongo, así que la descarga corre dentro de su pod con `kubectl exec`.
#
# Uso:
#   ./descargar-carrera.sh <session_key>
#
# Ejemplo:
#   ./descargar-carrera.sh 9158
set -euo pipefail

NS="${POLEBET_NS:-polebet}"

if [ $# -lt 1 ]; then
  echo "Uso: $0 <session_key>" >&2
  echo "   session_key: ID de la sesión de OpenF1 a descargar." >&2
  exit 1
fi

SESSION_KEY="$1"

kubectl exec -n "$NS" deploy/ingestor -- /app/ingestor descargar "$SESSION_KEY"
