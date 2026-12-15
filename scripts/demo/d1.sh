#!/usr/bin/env bash
# d1.sh — Escenario D1 · Load Balancer (P4, sección 3.1).
#
# Uso:
#   ./d1.sh sin     # 1 réplica del orquestador; todo el tráfico a una IP
#   ./d1.sh con     # 3 réplicas + least_conn; borra una réplica en plena carga
#
# Variables: GW (obligatoria), CA, NS, KUBECTL. Ver demo-lib.sh.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

MODO="${1:-}"
case "$MODO" in sin|con) ;; *) echo "Uso: $0 sin|con" >&2; exit 1 ;; esac

exigir_entorno

if [ "$MODO" = "sin" ]; then
  intro "D1 · Load Balancer — SIN patrón" \
    "si con 1 réplica del orquestador todo el tráfico cae en una sola instancia" \
    "orquestador=1 réplica; k6: 10 usuarios, 20s, 3 peticiones/iteración (billetera+eventos+apuesta), ~24 req/s; cuenta peticiones por IP en el log del Gateway"
else
  intro "D1 · Load Balancer — CON patrón" \
    "si con 3 réplicas el Gateway reparte la carga y sobrevive a la caída de una" \
    "orquestador=3 réplicas; k6: 10 usuarios, 30s, ~24 req/s; a los 10s borra 1 pod y recuenta las IPs (espera http_req_failed ~0%)"
fi
K6_SCRIPT="$RAIZ/scripts/carga_d1.js"
[ -f "$K6_SCRIPT" ] || { fallo "no existe $K6_SCRIPT"; exit 1; }

# Corre k6 local si existe; si no, con la imagen grafana/k6 por Docker.
correr_k6() {
  local dur="$1"
  if command -v k6 >/dev/null 2>&1; then
    BASE_URL="$GW" VUS=10 DURATION="$dur" k6 run --insecure-skip-tls-verify "$K6_SCRIPT"
  elif command -v docker >/dev/null 2>&1; then
    aviso "k6 no está local; usando la imagen grafana/k6"
    docker run --rm -i --network host \
      -e BASE_URL="$GW" -e VUS=10 -e DURATION="$dur" \
      -v "$RAIZ/scripts:/scripts:ro" grafana/k6 run --insecure-skip-tls-verify /scripts/carga_d1.js
  else
    fallo "no hay ni k6 ni docker para generar carga"; exit 1
  fi
}

# Conteo de peticiones por réplica desde el log del Gateway (patrón IP:8081).
conteo_replicas() {
  local desde="$1"
  paso "Peticiones por réplica (log del Gateway)"
  local datos
  datos=$(k logs deploy/gateway --since-time="$desde" 2>/dev/null \
    | grep -oE '10\.42\.[0-9]+\.[0-9]+:8081' | sort | uniq -c | sort -rn || true)
  if [ -z "$datos" ]; then
    aviso "conteo vacío: revisa que el Gateway loguee en formato con_instancia (kubectl logs deploy/gateway --tail=3)"
    return
  fi
  local total
  total=$(echo "$datos" | awk '{s+=$1} END{print s}')
  printf '  %-24s %10s %7s\n' "réplica" "peticiones" "%"
  echo "$datos" | while read -r cuenta ip; do
    printf '  %-24s %10s %6.1f%%\n' "$ip" "$cuenta" "$(awk "BEGIN{print $cuenta*100/$total}")"
  done
  ok "total: $total peticiones"
}

if [ "$MODO" = "sin" ]; then
  paso "D1 SIN patrón: escalando orquestador a 1 réplica"
  k scale deploy orquestador --replicas=1
  k rollout status deploy orquestador
  k get endpointslices -l kubernetes.io/service-name=orquestador-headless
  aviso "esperando 10 s a que el Gateway reresuelva el Service headless"
  sleep 10

  T0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  paso "Carga con k6 (10 VUs, 20 s)"
  correr_k6 20s
  conteo_replicas "$T0"
  aviso "Se espera UNA sola IP con todas las peticiones."

else
  paso "D1 CON patrón: escalando orquestador a 3 réplicas"
  k scale deploy orquestador --replicas=3
  k rollout status deploy orquestador
  k get pods -l app=orquestador -o wide
  aviso "esperando 10 s a que el Gateway reresuelva el Service headless"
  sleep 10

  T0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  paso "Carga con k6 (10 VUs, 30 s); a los 10 s se borra una réplica"
  correr_k6 30s &
  K6PID=$!
  sleep 10
  VICTIMA=$(k get pods -l app=orquestador -o name | head -1)
  paso "Borrando $VICTIMA en plena carga"
  k delete "$VICTIMA"
  wait "$K6PID" || true

  conteo_replicas "$T0"
  aviso "Se esperan 3-4 IPs (las réplicas + el reemplazo) y http_req_failed en 0,00%."
fi

paso "D1 ($MODO) terminado"
