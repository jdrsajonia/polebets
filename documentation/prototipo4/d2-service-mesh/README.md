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

Pendiente para el jueves 10 (antes) y el viernes 11 (después, con la malla):

- `antes/`: k6 sobre compra y billetera con `kubectl scale deploy pagos --replicas=3`,
  peticiones por réplica en `kubectl logs`, p95 de k6, `kubectl top pod` y `tcpdump` Orquestador → Pagos en claro.
- `despues/`: `linkerd check` y `linkerd check --proxy -n polebet`, la misma prueba de k6,
  `linkerd viz stat pod -n polebet -l app=pagos`, `linkerd viz stat deploy`, `linkerd viz routes`,
  `linkerd viz edges` con mTLS y el mismo `tcpdump`, ahora cifrado.

Si el reparto ya era parejo en el antes, o si la malla agrega latencia, se reporta tal cual. El escenario
se sostiene entonces en las métricas por salto, que antes no existían.
