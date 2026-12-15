#!/usr/bin/env bash
# capacidad.sh — Curva de capacidad del sistema (¿cuántos usuarios soporta?).
#
# 1) Barrido grueso por los niveles de usuarios que se pasen.
# 2) Búsqueda binaria entre los dos niveles donde aparece la rodilla, para
#    estrechar el rango (o el valor) en que empieza a perderse rendimiento.
# 3) Exporta todas las mediciones a un CSV (resultados/capacidad/...).
#
# La prueba usa la distribución normal de pods (no toca réplicas). Sube el rate
# limiting del S5 a 10000 r/s para medir la capacidad REAL del backend y lo
# RESTAURA al terminar (también con Ctrl+C o error). Subir/restaurar el límite
# reinicia el pod del Gateway (Nginx lee su config solo al arrancar).
#
# Uso:
#   ./capacidad.sh                       # niveles por defecto: 50 100 200 300 400
#   ./capacidad.sh 25 50 100 150 200     # niveles a medida
#   ANCHO=10 ./capacidad.sh 50 100 200   # para la binaria hasta un rango <=10 usuarios
#
# Variables: GW (obligatoria), CA, NS, KUBECTL, DURACION (30s), ANCHO (20).
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

exigir_entorno
command -v k6 >/dev/null 2>&1 || { fallo "este script necesita k6 local"; exit 1; }
command -v python3 >/dev/null 2>&1 || { fallo "este script necesita python3"; exit 1; }
K6_SCRIPT="$RAIZ/scripts/carga_d1.js"
[ -f "$K6_SCRIPT" ] || { fallo "no existe $K6_SCRIPT"; exit 1; }

NIVELES=("$@")
[ "${#NIVELES[@]}" -eq 0 ] && NIVELES=(50 100 200 300 400)
DURACION="${DURACION:-30s}"
ANCHO="${ANCHO:-20}"          # ancho de rango al que para la búsqueda binaria
RATE_ALTO="10000r/s"

intro "Curva de capacidad" \
  "cuántos usuarios aguanta el sistema antes de perder rendimiento (la rodilla)" \
  "k6 por niveles [${NIVELES[*]}] usuarios, ${DURACION} c/u, ~24 req/s por iteración; búsqueda binaria hasta rango ${ANCHO}; sube el rate del S5 a ${RATE_ALTO} durante la prueba y lo restaura al final"

SELLO="$(date +%Y%m%d-%H%M%S)"
OUTDIR="$RAIZ/resultados/capacidad"
mkdir -p "$OUTDIR"
CSV="$OUTDIR/capacidad-$SELLO.csv"
echo "fase,usuarios,peticiones,req_s,p95_ms,fallos_pct,r429" > "$CSV"

# --- Patch del rate del S5 -------------------------------------------------
patch_conf() {  # $1 = contenido del limites-zonas.conf
  local tmp; tmp=$(mktemp); printf '%s' "$1" > "$tmp"
  k patch configmap gateway-nginx --type merge \
    -p "$(python3 -c 'import json,sys;print(json.dumps({"data":{"limites-zonas.conf":open(sys.argv[1]).read()}}))' "$tmp")" >/dev/null
  rm -f "$tmp"
  k rollout restart deploy/gateway >/dev/null
  k rollout status deploy/gateway >/dev/null
}

paso "Leyendo el límite actual del S5 (ConfigMap gateway-nginx)"
CONF_ORIG=$(k get configmap gateway-nginx -o jsonpath='{.data.limites-zonas\.conf}')
RATE_ORIG=$(printf '%s' "$CONF_ORIG" | grep -oE 'rate=[0-9]+r/s' | head -1)
[ -n "$RATE_ORIG" ] || { fallo "no pude leer el rate de api_req; abortando"; exit 1; }
ok "rate original: $RATE_ORIG (se restaurará al final)"

RESTAURADO=0
restaurar_limite() {
  [ "$RESTAURADO" -eq 1 ] && return; RESTAURADO=1
  paso "Restaurando el límite del S5 a $RATE_ORIG y reiniciando el Gateway"
  patch_conf "$CONF_ORIG"
  ok "límite restaurado a $RATE_ORIG"
}
trap restaurar_limite EXIT INT TERM

paso "Subiendo el límite del S5 a $RATE_ALTO (solo durante la prueba)"
CONF_ALTO=$(printf '%s' "$CONF_ORIG" | sed "s|zone=api_req:\([0-9]*\)m rate=[0-9]*r/s|zone=api_req:\1m rate=$RATE_ALTO|")
patch_conf "$CONF_ALTO"
sleep 5
ok "límite subido; Gateway reiniciado"

# --- Ejecutar un nivel: imprime y devuelve "usuarios|reqs|rate|p95|fail|429" ---
RESULT_LINEA=""
medir() {  # $1 = fase (barrido/binaria)  $2 = VUS
  local fase="$1" VUS="$2" JSON; JSON=$(mktemp)
  paso "[$fase] $VUS usuarios ($DURACION)"
  BASE_URL="$GW" VUS="$VUS" DURATION="$DURACION" \
    k6 run --insecure-skip-tls-verify --summary-export "$JSON" "$K6_SCRIPT" >/dev/null 2>&1 || true
  RESULT_LINEA=$(python3 - "$JSON" "$VUS" <<'PY'
import json, sys
j = json.load(open(sys.argv[1])); vus = sys.argv[2]
m = j.get("metrics", {})
def val(n,k,d=0.0): return m.get(n,{}).get(k,d)
print(f'{vus}|{int(val("http_reqs","count"))}|{val("http_reqs","rate"):.0f}|'
      f'{val("http_req_duration","p(95)"):.0f}|{val("http_req_failed","value",0.0)*100:.2f}|'
      f'{int(val("respuestas_429","count",0.0))}')
PY
) || RESULT_LINEA="$VUS|?|?|?|?|?"
  rm -f "$JSON"
  IFS='|' read -r vus reqs rate p95 fail r429 <<<"$RESULT_LINEA"
  printf '  req/s=%s  p95=%sms  fallos=%s%%  (429=%s)\n' "$rate" "$p95" "$fail" "$r429"
  echo "$fase,$vus,$reqs,$rate,$p95,$fail,$r429" >> "$CSV"
}

# ¿este punto ya está "en la rodilla" respecto al anterior? (p95>2x, req/s cae, o fallos>1%)
es_rodilla() {  # $1 rate  $2 p95  $3 fail   contra PREV_RATE / PREV_P95
  awk "BEGIN{
    salta=($PREV_P95>0 && $2>$PREV_P95*2);
    cae=($1<$PREV_RATE*0.95);
    falla=($3>1.0);
    print (salta||cae||falla)?1:0
  }"
}

# --- 1) Barrido grueso -----------------------------------------------------
declare -a BARRIDO
PREV_RATE=0; PREV_P95=0
BAJO=""; ALTO=""     # niveles que encierran la rodilla
for VUS in "${NIVELES[@]}"; do
  medir "barrido" "$VUS"
  BARRIDO+=("$RESULT_LINEA")
  IFS='|' read -r vus reqs rate p95 fail r429 <<<"$RESULT_LINEA"
  if [ -z "$ALTO" ] && [ "$PREV_RATE" != "0" ] && [ "$(es_rodilla "$rate" "$p95" "$fail")" = "1" ]; then
    BAJO="$PREV_VUS"; ALTO="$vus"
  fi
  PREV_RATE="$rate"; PREV_P95="$p95"; PREV_VUS="$vus"
done

# --- 2) Búsqueda binaria entre BAJO y ALTO ---------------------------------
if [ -n "$BAJO" ] && [ -n "$ALTO" ]; then
  paso "Rodilla entre $BAJO y $ALTO usuarios; afinando con búsqueda binaria (ancho objetivo $ANCHO)"
  # p95 de referencia = el del nivel BAJO (buen rendimiento).
  P95_BUENO=$(printf '%s\n' "${BARRIDO[@]}" | awk -F'|' -v b="$BAJO" '$1==b{print $4}')
  while [ $(( ALTO - BAJO )) -gt "$ANCHO" ]; do
    MED=$(( (BAJO + ALTO) / 2 ))
    medir "binaria" "$MED"
    IFS='|' read -r vus reqs rate p95 fail r429 <<<"$RESULT_LINEA"
    # ¿el punto medio ya está degradado? (p95 > 2x el bueno, o fallos>1%)
    DEG=$(awk "BEGIN{print ($p95 > $P95_BUENO*2 || $fail>1.0)?1:0}")
    if [ "$DEG" = "1" ]; then ALTO="$MED"; else BAJO="$MED"; fi
  done
  RANGO="entre $BAJO y $ALTO usuarios (ancho $(( ALTO - BAJO )))"
else
  RANGO=""
fi

# --- Tabla final -----------------------------------------------------------
echo
paso "Curva de capacidad (distribución normal de pods, límite S5 elevado)"
printf '  %-8s %-10s %-11s %-7s %-9s %-8s %-6s\n' "FASE" "Usuarios" "Peticiones" "req/s" "p95(ms)" "Fallos%" "429"
# ordenar por usuarios para que la tabla se lea como una curva
tail -n +2 "$CSV" | sort -t, -k2,2n | while IFS=, read -r fase vus reqs rate p95 fail r429; do
  printf '  %-8s %-10s %-11s %-7s %-9s %-8s %-6s\n' "$fase" "$vus" "$reqs" "$rate" "$p95" "$fail" "$r429"
done

echo
if [ -n "$RANGO" ]; then
  aviso "La rodilla empieza $RANGO: ahí el p95 se dispara (o caen req/s / aparecen fallos)."
else
  aviso "No se vio la rodilla en estos niveles: el sistema aguantó hasta ${NIVELES[-1]} usuarios."
fi
ok "Datos exportados a: $CSV"
echo "  Para la gráfica:  python3 graficar_capacidad.py \"$CSV\""
