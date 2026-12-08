# NetworkPolicy: segmentación en Kubernetes

Convierte la segmentación por redes `internal: true` del `docker-compose.yml` en
NetworkPolicy que hace cumplir el controlador de k3s. El modelo es `default deny` de
ingress más una regla por destino que lista quién puede alcanzarlo.

## Archivos

| Archivo | Contenido |
|---|---|
| `00-default-deny.yaml` | Niega todo el ingress del namespace |
| `datos.yaml` | Ingress permitido hacia las bases y RabbitMQ |
| `apps.yaml` | Ingress permitido hacia los servicios de aplicación |

El egress no se restringe: un default deny de egress obligaría a declarar la salida de
cada pod (incluido DNS) y rompería la comunicación entre servicios. La segmentación se
controla sobre quién puede recibir, que es lo que verifica el escenario 3.
Ingestor y Pagos-consumer no reciben tráfico, así que `default-deny` los deja sin
ingress y no necesitan regla propia.

## Quién puede alcanzar a quién

| Destino | Origen permitido | Puerto |
|---|---|---|
| gateway | exterior (LoadBalancer); front (SSR) en 8080 | 80, 443, 8080 |
| front | gateway | 3000 |
| orquestador | gateway | 8081 |
| usuarios | gateway, orquestador, admin | 8001 |
| motor | gateway, orquestador | 8080 |
| pagos | orquestador, motor | 8000 |
| admin | gateway | 8003 |
| postgres-usuarios | usuarios | 5432 |
| postgres-pagos | pagos, pagos-consumer | 5432 |
| mongo | ingestor, motor | 27017 |
| redis | motor | 6379 |
| rabbitmq | admin, pagos-consumer, ingestor | 5672 |

## Aplicar

```bash
kubectl apply -f k8s/red/
```

## Verificar

Desde el Gateway, lo segmentado debe fallar y lo permitido debe responder:

```bash
kubectl -n polebet exec deploy/gateway -- wget -T 3 -qO- rabbitmq:15672   # falla
kubectl -n polebet exec deploy/gateway -- wget -T 3 -qO- pagos:8000       # falla
kubectl -n polebet exec deploy/gateway -- wget -T 3 -qO- orquestador:8081/health  # responde
```

La evidencia va en `documentation/prototipo4/seguridad/s3-segmentacion/`.
