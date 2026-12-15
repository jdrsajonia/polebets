#!/usr/bin/env bash
# bajar.sh — baja a 1 réplica todos los componentes que se replican
# (front, orquestador, pagos). Útil para dejar el cluster en estado mínimo
# antes de la demo. Para volver a 3: ./restaurar.sh
#
# Variables: NS, KUBECTL. Ver demo-lib.sh.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

if ! command -v "$KUBECTL" >/dev/null 2>&1; then
  fallo "no se encuentra '$KUBECTL' en el PATH."; exit 1
fi

REPLICADOS=(orquestador front pagos)

intro "Bajar replicados a 1" \
  "deja el cluster en estado mínimo (una sola instancia de cada servicio replicado)" \
  "escala orquestador, front y pagos a 1 réplica y espera el rollout"

paso "Bajando a 1 réplica: ${REPLICADOS[*]}"
for d in "${REPLICADOS[@]}"; do
  k scale deploy "$d" --replicas=1
done
for d in "${REPLICADOS[@]}"; do
  k rollout status deploy "$d"
done
ok "los tres en 1 réplica"

paso "Estado final"
k get deploy "${REPLICADOS[@]}" -o custom-columns='NAME:.metadata.name,REPLICAS:.spec.replicas,READY:.status.readyReplicas'
