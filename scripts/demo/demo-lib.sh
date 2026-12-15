# demo-lib.sh — utilidades comunes de los scripts de la demo (P4).
# No se ejecuta directo: lo cargan preparar.sh, d1.sh, c1.sh y restaurar.sh con `source`.
#
# Variables de entorno que leen todos los scripts:
#   GW       (obligatoria)  URL del Gateway, p.ej. https://100.77.200.64
#   CA       (por defecto services/gateway/certs/ca.crt)  CA del cluster
#   NS       (por defecto polebet)  namespace de Kubernetes
#   KUBECTL  (por defecto kubectl)  binario de kubectl a usar

# Raíz del repo = carpeta donde vive este archivo.
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CA="${CA:-$RAIZ/services/gateway/certs/ca.crt}"
NS="${NS:-polebet}"
KUBECTL="${KUBECTL:-kubectl}"

# Colores solo si la salida es una terminal.
if [ -t 1 ]; then
  C_OK=$'\033[0;32m'; C_ERR=$'\033[0;31m'; C_INFO=$'\033[0;36m'; C_WARN=$'\033[0;33m'; C_FIN=$'\033[0m'
else
  C_OK=''; C_ERR=''; C_INFO=''; C_WARN=''; C_FIN=''
fi

paso()  { printf '%s▶ %s%s\n' "$C_INFO" "$*" "$C_FIN"; }
ok()    { printf '%s  OK   %s%s\n' "$C_OK" "$*" "$C_FIN"; }
fallo() { printf '%s  FALLO%s %s\n' "$C_ERR" "$C_FIN" "$*" >&2; }
aviso() { printf '%s  ⚠ %s%s\n' "$C_WARN" "$*" "$C_FIN"; }

# intro "Título" "Qué prueba" "Cómo lo prueba" — banner breve al arrancar.
intro() {
  printf '%s╭─ %s%s\n' "$C_INFO" "$1" "$C_FIN"
  printf '%s│  Qué: %s%s\n' "$C_INFO" "$2" "$C_FIN"
  printf '%s│  Cómo: %s%s\n' "$C_INFO" "$3" "$C_FIN"
  printf '%s╰─%s\n' "$C_INFO" "$C_FIN"
}

# kubectl con el namespace de la demo ya fijado.
k() { $KUBECTL -n "$NS" "$@"; }

# curl contra el Gateway con la CA del cluster. Si CA no existe, cae a -k y avisa.
cgw() {
  if [ -f "$CA" ]; then
    curl -s --cacert "$CA" "$@"
  else
    curl -s -k "$@"
  fi
}

# Comprueba que las herramientas estén y que GW esté definida. Aborta si no.
exigir_entorno() {
  local faltan=0
  if [ -z "${GW:-}" ]; then
    fallo "La variable GW no está definida. Exporta, p.ej.: export GW=https://100.77.200.64"
    faltan=1
  fi
  for h in "$KUBECTL" curl; do
    if ! command -v "$h" >/dev/null 2>&1; then
      fallo "No se encuentra '$h' en el PATH."
      faltan=1
    fi
  done
  if [ ! -f "$CA" ]; then
    aviso "CA no encontrada en $CA: curl usará -k (inseguro). Dilo en la demo."
  fi
  [ "$faltan" -eq 0 ] || exit 1
}

# Código HTTP de una petición al Gateway (solo el número).
codigo_http() {
  cgw -o /dev/null -w '%{http_code}' "$@"
}

# UUID v4 portable (usa uuidgen si existe; si no, /proc o python).
uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    uuidgen
  elif [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid
  else
    python3 -c 'import uuid;print(uuid.uuid4())'
  fi
}
