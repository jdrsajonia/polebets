# Despliegue en Kubernetes: verificación

| Archivo | Contenido |
|---|---|
| [`gateway-prueba-local.md`](gateway-prueba-local.md) | Prueba del Gateway en un k3s de un nodo (T4-04g) |
| `evidencia/<fecha>/` | Salidas de [`k8s/apps/desplegar-verificar-guillermo.sh`](../../../k8s/apps/desplegar-verificar-guillermo.sh): pods, Services, Gateway, Pagos y Hot Spare del C1 |

Cada corrida del script crea una carpeta nueva en `evidencia/` con la fecha y
la hora de la corrida.
