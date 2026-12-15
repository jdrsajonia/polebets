#!/usr/bin/env bash
# c1.sh — Escenario C1 · Hot Spare de Pagos (P4, sección 3.2).
#
# Uso:
#   ./c1.sh sin     # 1 réplica de Pagos; al borrar el pod, la billetera falla
#   ./c1.sh con     # 3 réplicas activas; al borrar un pod, 0 fallos
#
# Variables: GW (obligatoria), CA, NS, KUBECTL. Ver demo-lib.sh.
# Requiere la cookie del jugador demo en /tmp/polebet-demo.cookies (corre preparar.sh antes).
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

MODO="${1:-}"
case "$MODO" in sin|con) ;; *) echo "Uso: $0 sin|con" >&2; exit 1 ;; esac

exigir_entorno

if [ "$MODO" = "sin" ]; then
  intro "C1 · Hot Spare de Pagos — SIN patrón" \
    "si con 1 réplica de Pagos, al caer el pod, la billetera deja de responder" \
    "Pagos=1 réplica; 1 cliente pide /api/billetera cada 0.2s (5 req/s); borra el pod a los 5s y cuenta fallos hasta que vuelve (espera endpoints=0 y varios fallos)"
else
  intro "C1 · Hot Spare de Pagos — CON patrón" \
    "si con 3 réplicas activas, al caer un pod, el jugador no se entera (0 fallos)" \
    "Pagos=3 réplicas; 1 cliente pide /api/billetera cada 0.2s (5 req/s); borra 1 pod a los 5s y cuenta fallos (espera 0 fallos y endpoints mínimo=2)"
fi

COOKIES="/tmp/polebet-demo.cookies"
[ -f "$COOKIES" ] || { fallo "no hay cookie en $COOKIES. Corre ./preparar.sh primero."; exit 1; }

# Mínimo de endpoints listos observado durante la prueba (en background).
MIN_EP_FILE="/tmp/polebet-c1-minep"
vigilar_endpoints() {
  echo 99 > "$MIN_EP_FILE"
  while :; do
    local n
    n=$(k get endpointslices -l kubernetes.io/service-name=pagos \
        -o jsonpath='{range .items[*]}{range .endpoints[*]}{.conditions.ready}{"\n"}{end}{end}' 2>/dev/null \
        | grep -c true) || n=0
    local cur; cur=$(cat "$MIN_EP_FILE" 2>/dev/null || echo 99)
    [ "$n" -lt "$cur" ] && echo "$n" > "$MIN_EP_FILE"
    sleep 0.3
  done
}

LOG="/tmp/polebet-c1-$MODO.log"
: > "$LOG"

# Bucle de consulta a la billetera (5 r/s) en background; escribe hora y código.
bucle_billetera() {
  while :; do
    echo "$(date +%T) $(codigo_http -b "$COOKIES" "$GW/api/billetera")" >> "$LOG"
    sleep 0.2
  done
}

if [ "$MODO" = "con" ]; then
  # El breaker del C4 pudo abrirse en el 'sin'; espera hasta 35 s desde entonces.
  if [ -f /tmp/polebet-c1-sin.ts ]; then
    T_SIN=$(cat /tmp/polebet-c1-sin.ts); AHORA=$(date +%s)
    FALTA=$(( 35 - (AHORA - T_SIN) ))
    if [ "$FALTA" -gt 0 ]; then
      aviso "esperando ${FALTA}s por si el circuit breaker del C4 sigue abierto"
      sleep "$FALTA"
    fi
  fi
fi

if [ "$MODO" = "sin" ]; then
  paso "C1 SIN patrón: escalando Pagos a 1 réplica"
  k scale deploy pagos --replicas=1
  k rollout status deploy pagos
  REPLICAS=1
else
  paso "C1 CON patrón: escalando Pagos a 3 réplicas"
  k scale deploy pagos --replicas=3
  k rollout status deploy pagos
  k get pods -l app=pagos -o wide
  REPLICAS=3
fi

vigilar_endpoints & VIG_PID=$!
bucle_billetera &   BUC_PID=$!
limpiar() { kill "$VIG_PID" "$BUC_PID" 2>/dev/null || true; }
trap limpiar EXIT

paso "Consultando la billetera 5 r/s; borrando un pod de Pagos en 5 s"
sleep 5

if [ "$MODO" = "sin" ]; then
  # Dar margen a que termine el scale-down antes de borrar el pod activo.
  sleep 3
fi
# Borrar el único/primer pod de Pagos en estado Running, por nombre.
k delete "$(k get pods -l app=pagos --field-selector=status.phase=Running -o name | head -1)"

# Esperar a que vuelva el servicio: 10 respuestas 200 seguidas.
paso "Esperando la recuperación (10 respuestas 200 seguidas)"
SEGUIDAS=0
for _ in $(seq 1 300); do   # hasta ~60 s
  ULT=$(tail -1 "$LOG" 2>/dev/null | awk '{print $2}')
  if [ "$ULT" = "200" ]; then SEGUIDAS=$((SEGUIDAS+1)); else SEGUIDAS=0; fi
  [ "$SEGUIDAS" -ge 10 ] && break
  sleep 0.2
done
# En 'con' se da un margen extra tras la recuperación.
[ "$MODO" = "con" ] && sleep 15

limpiar; trap - EXIT

# Marca de tiempo para que el 'con' respete la ventana del C4.
[ "$MODO" = "sin" ] && date +%s > /tmp/polebet-c1-sin.ts

# Resultados.
TOTAL=$(wc -l < "$LOG" | tr -d ' ')
FALLIDAS=$(grep -vc ' 200$' "$LOG") || FALLIDAS=0
MIN_EP=$(cat "$MIN_EP_FILE" 2>/dev/null || echo '?')
SEG_FALLO=$(awk '$2!=200{c++} END{printf "%.1f", c*0.2}' "$LOG")

paso "Resultado C1 ($MODO)"
printf '  peticiones totales : %s\n' "$TOTAL"
if [ "$FALLIDAS" -eq 0 ]; then
  ok "peticiones fallidas: 0"
else
  aviso "peticiones fallidas: $FALLIDAS (~${SEG_FALLO}s de corte)"
fi
printf '  mínimo de endpoints listos observado: %s (réplicas=%s)\n' "$MIN_EP" "$REPLICAS"
if [ "$MODO" = "con" ]; then
  aviso "Se esperaba: 0 fallidas y mínimo de endpoints = 2."
else
  aviso "Se esperaba: N fallidas durante el arranque en frío y mínimo de endpoints = 0."
fi
