#!/usr/bin/env bash
# preparar.sh — verificación y preparación del cluster para la demo (P4, sección 2).
#
# Uso:
#   ./preparar.sh                                  # solo verifica + jugador demo
#   ./preparar.sh --carrera 9165 --minutos 15      # además descarga y programa la carrera
#   ./preparar.sh --carrera 9165 --minutos 15 --bots 4   # además inscribe bots
#
# Variables: GW (obligatoria), CA, NS, KUBECTL. Ver demo-lib.sh.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/demo-lib.sh"

CARRERA=""; MINUTOS=15; BOTS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --carrera) CARRERA="$2"; shift 2 ;;
    --minutos) MINUTOS="$2"; shift 2 ;;
    --bots)    BOTS="${2:-4}"; shift 2 ;;
    *) fallo "Opción desconocida: $1"; exit 1 ;;
  esac
done

exigir_entorno

COOKIES="/tmp/polebet-demo.cookies"
DEMO_EMAIL="demo@polebet.co"
DEMO_PASS="clave-demo-123"

intro "Preparar la demo" \
  "verifica que el cluster y el Gateway estén listos y deja un jugador con sesión" \
  "chequea nodos/deployments/health/límite S5; registra y loguea al jugador demo (y, con flags, carrera y bots)"

# ---------------------------------------------------------------------------
# 1. Verificación del cluster
# ---------------------------------------------------------------------------
paso "Verificando acceso al cluster"
if k get --raw='/readyz' >/dev/null 2>&1 || k get nodes >/dev/null 2>&1; then
  ok "kubectl llega al cluster (namespace $NS)"
else
  fallo "kubectl no llega al cluster. Revisa KUBECONFIG."
  exit 1
fi

paso "Verificando servidor + al menos 3 agentes Ready"
SERVIDOR_READY=$(k get nodes --no-headers | awk '$2=="Ready" && $3 ~ /control-plane/{c++} END{print c+0}')
AGENTES_READY=$(k get nodes --no-headers | awk '$2=="Ready" && $3 !~ /control-plane/{c++} END{print c+0}')
NO_READY=$(k get nodes --no-headers | awk '$2!="Ready"{print $1}' | paste -sd, - || true)
if [ "$SERVIDOR_READY" -ge 1 ] && [ "$AGENTES_READY" -ge 3 ]; then
  ok "servidor Ready y $AGENTES_READY agentes Ready (mínimo 3)"
  [ -n "$NO_READY" ] && aviso "nodos no Ready (ignorados): $NO_READY"
else
  fallo "faltan nodos: servidor Ready=$SERVIDOR_READY (se necesita 1), agentes Ready=$AGENTES_READY (se necesitan 3)"
  [ -n "$NO_READY" ] && aviso "no Ready: $NO_READY"
fi

paso "Verificando Deployments disponibles"
NO_DISP=$(k get deploy --no-headers | awk '{split($2,r,"/"); if (r[1]!=r[2]) print $1" ("$2")"}' || true)
if [ -z "$NO_DISP" ]; then
  ok "todos los Deployments con sus réplicas listas"
else
  aviso "Deployments no completos: $NO_DISP"
fi

paso "Verificando salud del Gateway"
HS=$(codigo_http "$GW/health" || true)
if [ "$HS" = "200" ]; then
  ok "$GW/health responde 200"
else
  fallo "$GW/health respondió $HS (esperado 200)"
fi

paso "Verificando el límite del S5 (api_req = 50 r/s)"
if k get configmap gateway-nginx -o yaml 2>/dev/null | grep -qE 'api_req.*rate=50r/s'; then
  ok "rate limiting en 50 r/s (valores normales)"
else
  aviso "no se confirmó api_req=50r/s en el ConfigMap gateway-nginx; revísalo a mano"
fi

# ---------------------------------------------------------------------------
# 2. Jugador de la demo (idempotente)
# ---------------------------------------------------------------------------
paso "Registrando/verificando el jugador demo ($DEMO_EMAIL)"
RS=$(codigo_http -X POST "$GW/api/registro" -H 'Content-Type: application/json' \
  -d "{\"nombre\":\"Demo\",\"email\":\"$DEMO_EMAIL\",\"contrasena\":\"$DEMO_PASS\"}" || true)
case "$RS" in
  201) ok "jugador creado (201)" ;;
  409) ok "jugador ya existía (409)" ;;
  *)   aviso "registro respondió $RS (201 o 409 son lo esperado)" ;;
esac

paso "Login del jugador demo"
LS=$(cgw -c "$COOKIES" -o /dev/null -w '%{http_code}' \
  -X POST "$GW/api/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$DEMO_EMAIL\",\"password\":\"$DEMO_PASS\"}" || true)
if [ "$LS" = "200" ]; then
  ok "login 200; cookie en $COOKIES"
else
  fallo "login respondió $LS (esperado 200). ¿Cuenta bloqueada por el S5?"
fi

paso "Consultando saldo"
SALDO=$(cgw -b "$COOKIES" "$GW/api/billetera" || true)
ok "billetera: $SALDO"

# ---------------------------------------------------------------------------
# 3. Carrera + simulación (opcional)
# ---------------------------------------------------------------------------
admin_token() {
  local ae ap
  ae=$(k get secret usuarios-env -o jsonpath='{.data.ADMIN_EMAIL}' | base64 -d)
  ap=$(k get secret usuarios-env -o jsonpath='{.data.ADMIN_PASSWORD}' | base64 -d)
  cgw -X POST "$GW/api/admin/login" -H 'Content-Type: application/json' \
    -d "{\"email\":\"$ae\",\"password\":\"$ap\"}" \
    | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])'
}

if [ -n "$CARRERA" ]; then
  paso "Login de administrador"
  TOKEN=$(admin_token || true)
  if [ -z "${TOKEN:-}" ]; then fallo "no se obtuvo token de admin"; exit 1; fi
  ok "token de admin obtenido (no se imprime)"

  paso "¿La carrera $CARRERA ya está descargada?"
  CARRERAS=$(cgw "$GW/api/admin/carreras" -H "Authorization: Bearer $TOKEN" || echo '[]')
  if echo "$CARRERAS" | grep -q "\"$CARRERA\""; then
    ok "carrera $CARRERA ya descargada"
  else
    aviso "carrera $CARRERA no está; descargando (puede tardar ~13 min)..."
    k exec deploy/ingestor -- /app/ingestor descargar "$CARRERA"
    ok "descarga de $CARRERA terminada"
  fi

  paso "Programando la simulación de $CARRERA ($MINUTOS min de anticipación)"
  SIM=$(codigo_http -X POST "$GW/api/admin/simulacion" -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "{\"race_id\":\"$CARRERA\",\"minutos_anticipacion\":$MINUTOS}" || true)
  case "$SIM" in
    200|201) ok "simulación programada ($SIM)" ;;
    409)     ok "ya había una simulación programada/en curso (409)" ;;
    *)       aviso "simulación respondió $SIM" ;;
  esac
fi

# ---------------------------------------------------------------------------
# 4. Bots: compra + inscripción (opcional)
# ---------------------------------------------------------------------------
if [ -n "$BOTS" ]; then
  N="${BOTS:-4}"
  paso "Preparando $N bots (registro, compra e inscripción)"

  # Esperar a que exista un evento programado (el Motor lo crea al ver la simulación).
  EVENTO=""
  for i in $(seq 1 24); do   # 24 * 5 s = 2 min
    EV=$(cgw -b "$COOKIES" "$GW/api/eventos" || echo '[]')
    EVENTO=$(echo "$EV" | python3 -c '
import sys,json
try: d=json.load(sys.stdin)
except Exception: d=[]
ev=d.get("eventos",d) if isinstance(d,dict) else d
for e in ev:
    if str(e.get("estado",""))=="programado":
        print(e.get("evento_id") or e.get("id") or ""); break
' 2>/dev/null || true)
    [ -n "$EVENTO" ] && break
    sleep 5
  done
  if [ -z "$EVENTO" ]; then
    aviso "no apareció un evento programado en 2 min; ¿programaste la simulación?"
  else
    ok "evento programado: $EVENTO"
  fi

  for n in $(seq 1 "$N"); do
    BE="bot$n@polebet.co"; BP="bot-demo-123"
    codigo_http -X POST "$GW/api/registro" -H 'Content-Type: application/json' \
      -d "{\"nombre\":\"Bot $n\",\"email\":\"$BE\",\"contrasena\":\"$BP\"}" >/dev/null || true
    BC="/tmp/polebet-bot$n.cookies"
    cgw -c "$BC" -o /dev/null \
      -X POST "$GW/api/auth/login" -H 'Content-Type: application/json' \
      -d "{\"email\":\"$BE\",\"password\":\"$BP\"}" || true
    # Compra de PoleCoins (idempotente con Idempotency-Key).
    codigo_http -b "$BC" -X POST "$GW/api/billetera/compras" \
      -H 'Content-Type: application/json' -H "Idempotency-Key: $(uuid)" \
      -d '{"monto_cop":100000}' >/dev/null || true
    if [ -n "$EVENTO" ]; then
      IS=$(codigo_http -b "$BC" -X POST "$GW/api/eventos/$EVENTO/inscripcion" || true)
      case "$IS" in
        200|201) ok "bot$n inscrito ($IS)" ;;
        409)     ok "bot$n ya estaba inscrito (409)" ;;
        *)       aviso "bot$n inscripción respondió $IS" ;;
      esac
    fi
  done

  if [ -n "$EVENTO" ]; then
    DET=$(cgw -b "$COOKIES" "$GW/api/eventos/$EVENTO" || echo '{}')
    INSCRITOS=$(echo "$DET" | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except Exception: d={}
print(d.get("inscritos", d.get("evento",{}).get("inscritos","?")))' 2>/dev/null || echo '?')
    ok "inscritos en el evento: $INSCRITOS"
  fi
fi

paso "Preparación terminada"
