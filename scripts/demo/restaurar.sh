#!/usr/bin/env bash
# restaurar.sh — deja el cluster como estaba tras la demo (P4, sección 5).
# Orquestador, Front y Pagos vuelven a 3 réplicas.
#
# Variables: GW (no se usa aquí), CA, NS, KUBECTL. Ver demo-lib.sh.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

# Aquí no se necesita GW; solo kubectl.
if ! command -v "$KUBECTL" >/dev/null 2>&1; then
  fallo "no se encuentra '$KUBECTL' en el PATH."; exit 1
fi

REPLICADOS=(orquestador front pagos)

intro "Restaurar replicados a 3" \
  "devuelve el cluster a su estado normal tras la demo" \
  "escala orquestador, front y pagos a 3 réplicas y espera el rollout"

paso "Restaurando a 3 réplicas: ${REPLICADOS[*]}"
for d in "${REPLICADOS[@]}"; do
  k scale deploy "$d" --replicas=3
done
for d in "${REPLICADOS[@]}"; do
  k rollout status deploy "$d"
done
ok "los tres en 3 réplicas"

paso "Estado final"
k get pods -o wide
