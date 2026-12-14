# Prototipo 4: desempeño, confiabilidad e interoperabilidad

El sistema corre en un cluster k3s de varios nodos unidos por Tailscale. Los
manifiestos están en [`k8s/`](../../k8s/README.md). Cada escenario tiene su
carpeta con la evidencia `antes/` y `despues/` y un `README.md` con los
comandos exactos.

## Escenarios

| Escenario | Patrón | Dueño | Carpeta |
|---|---|---|---|
| D1 | Load Balancer | Michael | [`d1-load-balancer/`](d1-load-balancer/README.md) |
| D2 | Service Mesh (Linkerd) | Daniel | [`d2-service-mesh/`](d2-service-mesh/README.md) |
| C1 | Replication: Hot Spare de Pagos | Guillermo | [`c1-hot-spare/`](c1-hot-spare/README.md) |
| C2 | Service Discovery | Misael | [`c2-service-discovery/`](c2-service-discovery/README.md) |
| C3 | Cluster | Tomás | [`c3-cluster/`](c3-cluster/README.md) |
| C4 | Circuit Breaker | William | [`c4-circuit-breaker/`](c4-circuit-breaker/README.md) |
| I1 | Adapter sobre el Ingestor (OpenF1) | Iván | [`i1-interoperabilidad/`](i1-interoperabilidad/README.md) |

## Seguridad: escenarios del P3 en Kubernetes

Solo llevan evidencia después. El antes es el del P3, congelado en el tag
`p3-final` ([`../prototipo3/`](../prototipo3/)).

| Escenario | Patrón | Dueño | Carpeta |
|---|---|---|---|
| S1 | Secure Channel | Juan Diego | [`seguridad/s1-secure-channel/`](seguridad/s1-secure-channel/README.md) |
| S2 | Reverse Proxy | Daniel | [`seguridad/s2-reverse-proxy/`](seguridad/s2-reverse-proxy/README.md) |
| S3 | Network Segmentation | Tomás | [`seguridad/s3-segmentacion/`](seguridad/s3-segmentacion/README.md) |
| S4 | Autenticación entre servicios | William | [`seguridad/s4-auth-servicios/`](seguridad/s4-auth-servicios/README.md) |
| S5 | Rate Limiting | Michael | [`seguridad/s5-rate-limiting/`](seguridad/s5-rate-limiting/README.md) |

## Otros

| Carpeta | Contenido |
|---|---|
| [`t4-14-performance/`](t4-14-performance/README.md) | Pruebas de desempeño con todo integrado (Michael y Daniel) |
| [`despliegue-k8s/`](despliegue-k8s/README.md) | Prueba local del Gateway y salidas del script de verificación del despliegue (Guillermo) |
| [`vistas/`](vistas/vista-cyc.md) | Vista C&C (Guillermo). Los diagramas `.drawio` de las demás vistas están en el Drive del equipo |
