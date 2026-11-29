#!/usr/bin/env bash

set -euo pipefail

# Verificar permisos de ejecución.
if [[ $EUID -ne 0 ]]; then
    echo "Error: ejecutar el script con sudo."
    exit 1
fi

echo "=== Configuración del cuello de botella ==="

# Interfaces virtuales de la topología experimental.
interfaces=(
    "sender_a:a-eth0"
    "sender_b:b-eth0"
    "router:r-eth0"
    "router:r-eth1"
    "router:r-eth2"
    "receiver:rx-eth0"
)

# 1. Verificar la existencia de la topología.
echo "[1/5] Verificando topología experimental..."

for par in "${interfaces[@]}"; do
    ns="${par%%:*}"
    iface="${par#*:}"

    if ! ip netns exec "$ns" ip link show dev "$iface" >/dev/null 2>&1; then
        echo "Error: no se encuentra $ns / $iface."
        echo "Ejecutar setup_topology.sh previamente."
        exit 1
    fi
done

# 2. Cargar los módulos de control de tráfico.
echo "[2/5] Cargando módulos HTB y NetEm..."

modprobe sch_htb
modprobe sch_netem

# 3. Desactivar los mecanismos de offloading.
echo "[3/5] Desactivando TSO, GSO y GRO..."

for par in "${interfaces[@]}"; do
    ns="${par%%:*}"
    iface="${par#*:}"

    ip netns exec "$ns" ethtool -K "$iface" \
        tso off gso off gro off

    echo "Offloading desactivado: $ns / $iface"
done

# 4. Configurar el cuello de botella.
echo "[4/5] Configurando cuello de botella de 20 Mbps..."

# Eliminar la disciplina raíz anterior, si existe.
if ip netns exec router tc qdisc show dev r-eth2 |
    grep -q '^qdisc .* root' &&
    ! ip netns exec router tc qdisc show dev r-eth2 |
    grep -q '^qdisc noqueue'; then

    ip netns exec router tc qdisc del dev r-eth2 root
fi

# Crear la disciplina raíz HTB.
ip netns exec router tc qdisc add dev r-eth2 \
    root handle 1: htb default 10

# Crear la clase con los parámetros calibrados.
ip netns exec router tc class add dev r-eth2 \
    parent 1: classid 1:10 htb \
    rate 20mbit ceil 20mbit \
    burst 32k cburst 32k quantum 1514

# Crear la disciplina hija NetEm.
ip netns exec router tc qdisc add dev r-eth2 \
    parent 1:10 handle 10: netem limit 200

# 5. Verificar la configuración aplicada.
echo "[5/5] Verificando configuración final..."

echo ""
echo "=== Estado de offloading ==="

for par in "${interfaces[@]}"; do
    ns="${par%%:*}"
    iface="${par#*:}"

    echo "--- $ns / $iface ---"

    ip netns exec "$ns" ethtool -k "$iface" |
        grep -E '^(tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload):'
done

echo ""
echo "=== Disciplinas de cola ==="

ip netns exec router tc -s qdisc show dev r-eth2

echo ""
echo "=== Clase HTB ==="

ip netns exec router tc -d class show dev r-eth2

echo ""
echo "=== Configuración del cuello de botella finalizada ==="
