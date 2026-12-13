# D2 — Service Mesh con Linkerd (Desempeño)

Dueño: Daniel. Rama: `p4/service-mesh`, que se mergea de última, después de la tanda 2.
La instalación y los puertos están en [`k8s/linkerd/README.md`](../../../k8s/linkerd/README.md).

## Escenario

| Parte | Valor |
|---|---|
| Fuente | El Orquestador y el Motor, que llaman a Pagos con el `http.Client` de Go (conexiones keep-alive) |
| Estímulo | Carga sostenida de compras y consultas de billetera (k6 a través del Gateway) |
| Artefacto | Las llamadas internas Orquestador → Pagos, Motor → Pagos y Orquestador → Usuarios/Motor, con Pagos en 3 réplicas (C1) |
| Entorno | Operación normal en el cluster k3s del equipo, namespace `polebet`, con las NetworkPolicy del S3 aplicadas |
| Respuesta | El proxy de Linkerd reparte las llamadas por petición (EWMA) entre las réplicas, mide cada salto y lo cifra con mTLS, sin cambiar el código |
| Medida | Cada réplica de Pagos recibe el **33 % ± 5 %** de las peticiones, y se reporta el **p95 del salto Orquestador → Pagos** (`linkerd viz stat`/`routes`) |

## Problema

El D1 balancea la entrada (Gateway → Orquestador), pero las llamadas entre servicios no se balancean
bien ni se pueden medir:

- **Reparto por conexión.** El Service de Kubernetes reparte por conexión (capa 4). Como el `http.Client`
  de Go reutiliza conexiones, cada conexión manda todas sus peticiones a la misma réplica de Pagos y el
  reparto puede quedar desigual.
- **Sin métricas por salto.** Solo existe la latencia de punta a punta de k6.
- **Tráfico interno en claro.** El TLS del P3 termina en el Gateway; entre servicios el JSON y los tokens
  del escenario 4 viajan en HTTP plano.

## Táctica

**Schedule resources** (Manage Resources, Bass): el recurso compartido (las réplicas de Pagos) se asigna
por petición y según la latencia observada, no por conexión.

## Patrón

**Service Mesh**: un proxy (sidecar) en cada pod de aplicación, controlado por el plano de control de
Linkerd. La malla es infraestructura transversal, por debajo de la comunicación de cada servicio, y no
agrega módulos al código. Los reintentos se quedan en el código, junto al breaker del C4.

El Gateway queda sin sidecar, para que el reparto del D1 siga siendo atribuible a Nginx. Por eso la arista
Gateway → servicios no lleva mTLS. Las bases de datos y RabbitMQ también quedan fuera de la malla.

## Prototipo T4-08

Prueba en un k3s propio de un nodo (Linkerd edge-26.12.1), con 3 réplicas de un "Pagos falso"
(`traefik/whoami`) y un cliente keep-alive (`fortio -c 2`). Detalle, manifiestos y salidas en
[`prototipo-t4-08/`](prototipo-t4-08/README.md).

**Reparto antes y después** (3000 peticiones):

| | Réplica 1 | Réplica 2 | Réplica 3 | Latencia del cliente (prom. / p99) |
|---|---|---|---|---|
| Sin malla | 50,0 % | 50,0 % | 0,0 % | 0,68 ms / 1,14 ms |
| Con Linkerd | 32,3 % | 32,9 % | 34,7 % | 1,75 ms / 2,93 ms |

Sin malla, cada una de las 2 conexiones quedó pegada a una réplica y la tercera no recibió nada. Con la
malla, el reparto cumple la medida, a cambio de alrededor de 1 ms por petición (dos proxies en el camino).
`linkerd viz edges` muestra `SECURED √` en la arista cliente → Pagos, y el `tcpdump` pasa de mostrar la
cabecera `Authorization` en claro a mostrar solo TLS.

**Fallo con las NetworkPolicy y arreglo.** Con las políticas del estilo del S3 (default deny, DNS y egress
solo dentro del namespace), los pods mallados no arrancan: el proxy no llega al plano de control y se queda
en `Init:1/2`. Con el egress al plano de control arrancan, pero las llamadas dan timeout, porque entre pods
mallados el proxy cliente le habla al 4143 del servidor. El arreglo es un archivo nuevo de políticas
(`k8s/red/linkerd.yaml`), que se suma a las de Tomás:

- Egress de los pods mallados al namespace `linkerd`: TCP 8080, 8086 y 8090.
- Ingress al 4143 de los servidores mallados, desde los mismos orígenes que su puerto de app.
- Ingress desde `linkerd-viz` al 4191 (métricas).
- 4190 (tap) no se abre. Los probes del kubelet no necesitan regla.

## Evidencia con PoleBet

Scripts en [`antes/`](antes/evidencia.sh) y [`despues/`](despues/evidencia.sh), con la carga de
[`k6-compra-billetera.js`](k6-compra-billetera.js) (`POST /api/billetera/compras` y `GET /api/billetera`).
Los scripts no aplican manifiestos; `kubectl apply/label` los corre Daniel. Cada paso queda en
`salidas/NN-nombre.txt`.

**Orden**

1. **Antes** (Deployments sin inyectar, Pagos en 3 réplicas, NetworkPolicy del S3):
   `BASE_URL=https://<IP> bash documentation/prototipo4/d2-service-mesh/antes/evidencia.sh`
2. Instalar Linkerd según [`k8s/linkerd/README.md`](../../../k8s/linkerd/README.md), aplicar las anotaciones
   y reiniciar: `kubectl -n polebet rollout restart deploy orquestador usuarios motor pagos admin`.
3. **Después**: `BASE_URL=https://<IP> bash documentation/prototipo4/d2-service-mesh/despues/evidencia.sh`

`VUS` (30) y `DURATION` (60s) se cambian por variable de entorno y deben ser iguales en las dos corridas.

**Rate limit del S5.** Durante la prueba hay que subir el límite del Gateway (zona `api_req`), como dice el
roadmap, para medir Pagos y no el limitador. El script acepta 429 como respuesta válida, pero un 429
frecuente falsea el reparto y las latencias.

**Qué se espera ver**

- Antes: reparto desigual entre las 3 réplicas (conexiones keep-alive pegadas), solo la latencia de k6 y el
  `tcpdump` Orquestador → Pagos con JSON y token en claro.
- Después: reparto más parejo entre réplicas (se reporta tal cual), p95 del salto Orquestador → Pagos en `viz routes`, `SECURED` en
  `viz edges` y `tcpdump` con TLS ilegible. Gateway → servicios sigue sin mTLS.

Si el reparto ya era parejo en el antes, o si la malla agrega latencia, se reporta tal cual. El escenario
se sostiene entonces en las métricas por salto, que antes no existían, y en el mTLS.

## Qué cambia en las vistas

- **C&C (Guillermo):** un sidecar (`linkerd-proxy`) en cada conector entre servicios de aplicación, que aporta
  reparto por petición (EWMA), métricas y mTLS, más el plano de control de Linkerd. La arista
  Gateway → servicios queda sin mTLS.
- **Despliegue (Tomás):** namespaces `linkerd` y `linkerd-viz`; contenedor `linkerd-proxy` en orquestador,
  usuarios, motor, pagos y admin. Sin sidecar: gateway, front, ingestor, pagos-consumer, bases y RabbitMQ.
- **Capas (Iván):** la malla es infraestructura transversal, por debajo de la comunicación de cada servicio.
- **Descomposición (Iván):** sin módulos nuevos; los reintentos siguen en el código.
