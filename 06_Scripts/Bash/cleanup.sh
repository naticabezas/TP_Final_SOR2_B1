#!/usr/bin/env bash

# Trabajo Práctico Final - SOR II
# Tema B1: Control de congestión TCP
# Script: cleanup.sh
# Descripción: eliminación de la topología
# base del laboratorio experimental.

set -euo pipefail

# Verificar privilegios de administrador.
if [[ $EUID -ne 0 ]]; then
    echo "Error: ejecutar el script con sudo."
    exit 1
fi

# Comprobar que no existan procesos activos
# dentro de los namespaces experimentales.
for ns in sender_a sender_b router receiver; do
    if ip netns list | awk '{print $1}' | grep -Fx "$ns" >/dev/null; then
        if [[ -n "$(ip netns pids "$ns")" ]]; then
            echo "Error: existen procesos activos en $ns."
            echo "Finalizarlos antes de eliminar la topología."
            exit 1
        fi
    fi
done

echo "=== Eliminación de la topología experimental ==="

# Eliminar únicamente los namespaces del laboratorio.
for ns in sender_a sender_b router receiver; do

    if ip netns list | awk '{print $1}' | grep -Fx "$ns" >/dev/null; then

        echo "Eliminando namespace: $ns"
        ip netns del "$ns"

    else

        echo "El namespace $ns no existe."

    fi

done

echo ""
echo "=== Limpieza finalizada correctamente ==="

echo "Namespaces restantes:"
ip netns list
