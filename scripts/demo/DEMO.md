# Scripts de la demo (P4)

Automatizan la demo de la `Guia_demo_P4.pdf` (secciones 3.1 y 3.2). Viven en la raíz
del repo. Pruébalos en el **ensayo**, no en clase.

## Variables (las leen todos)

| Variable  | Obligatoria | Por defecto                         |
|-----------|-------------|-------------------------------------|
| `GW`      | sí          | —  (p.ej. `https://100.77.200.64`)  |
| `CA`      | no          | `services/gateway/certs/ca.crt`     |
| `NS`      | no          | `polebet`                           |
| `KUBECTL` | no          | `kubectl`                           |

```bash
export KUBECONFIG=~/.kube/polebet.yaml
export GW=https://100.77.200.64
export CA=services/gateway/certs/ca.crt
```

Si no está la CA, los scripts caen a `curl -k` y lo avisan (dilo en la demo).
Ningún script guarda secretos en el repo ni imprime tokens o contraseñas completos.

## Flujo

```bash
# 1. Antes de la demo: verificar y dejar el jugador listo
./preparar.sh

#    Opcional: carrera en vivo + bots inscritos (tarda; hazlo con tiempo)
./preparar.sh --carrera 9165 --minutos 15 --bots 4

# 2. (Opcional) dejar todos los replicados en 1, por si acaso
./bajar.sh       # orquestador, front y pagos a 1 réplica

# 3. Escenario D1 (Load Balancer)
./d1.sh sin      # 1 réplica → una sola IP recibe todo
./d1.sh con      # 3 réplicas + least_conn, borra una en carga → 0 fallos

# 4. Escenario C1 (Hot Spare de Pagos)
./c1.sh sin      # 1 réplica → fallos durante el arranque en frío
./c1.sh con      # 3 réplicas → 0 fallos

# 5. Dejar todo como estaba
./restaurar.sh   # orquestador, front y pagos de vuelta a 3 réplicas
```

Mientras corren `d1.sh`/`c1.sh`, deja en otra terminal (T1) el
`kubectl get pods -o wide -w`: es lo que el profesor ve moverse.

## Qué salida esperar

- **`preparar.sh`**: una línea `OK`/`FALLO`/`⚠` por verificación. Al final, el saldo
  del jugador demo. Con `--bots`, cuántos quedaron inscritos.
- **`d1.sh sin`**: una tabla de peticiones por réplica con **una sola IP**.
- **`d1.sh con`**: tabla con **3-4 IPs** y, en el resumen de k6, `http_req_failed` en
  `0,00%` aunque se borró una réplica.
- **`c1.sh sin`**: `peticiones fallidas: N` (los 503 del arranque en frío) y
  `mínimo de endpoints listos: 0`.
- **`c1.sh con`**: `peticiones fallidas: 0` y `mínimo de endpoints listos: 2`.

## Notas

- `d1.sh` usa `k6` local si está; si no, la imagen `grafana/k6` por Docker.
- `c1.sh con` espera hasta 35 s tras `c1.sh sin` por si el circuit breaker del C4
  sigue abierto (lo gestiona solo).
- `c1.sh` necesita la cookie del jugador demo: corre `preparar.sh` antes.
- `bajar.sh` y `restaurar.sh` actúan sobre los tres replicados (orquestador,
  front, pagos): `bajar.sh` los pone en 1, `restaurar.sh` en 3.
- Correr `d1.sh`/`c1.sh` deja las réplicas cambiadas; termina siempre con
  `restaurar.sh`.
