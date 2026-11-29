#!/usr/bin/env bash

# Trabajo Práctico Final - SOR II
# Tema B1: Control de congestión TCP
# Script: setup_topology.sh
# Descripción: creación y configuración de la
# topología base del laboratorio experimental.

set -euo pipefail

# Verificar privilegios de administrador.
if [[ $EUID -ne 0 ]]; then
    echo "Error: ejecutar el script con sudo."
    exit 1
fi

# Verificar que no exista una topología previa.
for ns in sender_a sender_b router receiver; do
    if ip netns list | awk '{print $1}' | grep -Fx "$ns" >/dev/null; then
        echo "Error: el namespace $ns ya existe."
        echo "Ejecutar cleanup.sh antes de reconstruir."
        exit 1
    fi
done

echo "=== Creación de la topología experimental ==="

# 1. Crear los Network Namespaces.
echo "[1/7] Creando Network Namespaces..."

ip netns add sender_a
ip netns add sender_b
ip netns add router
ip netns add receiver

# 2. Activar las interfaces loopback.
echo "[2/7] Activando interfaces loopback..."

for ns in sender_a sender_b router receiver; do
    ip netns exec "$ns" ip link set lo up
done

# 3. Crear los enlaces virtuales Ethernet.
echo "[3/7] Creando interfaces veth..."

ip link add a-eth0 type veth peer name r-eth0
ip link add b-eth0 type veth peer name r-eth1
ip link add r-eth2 type veth peer name rx-eth0

# 4. Asignar las interfaces a los namespaces.
echo "[4/7] Asignando interfaces..."

ip link set a-eth0 netns sender_a
ip link set r-eth0 netns router

ip link set b-eth0 netns sender_b
ip link set r-eth1 netns router

ip link set r-eth2 netns router
ip link set rx-eth0 netns receiver

# 5. Configurar el direccionamiento IPv4.
echo "[5/7] Configurando direcciones IPv4..."

ip netns exec sender_a ip addr add 10.0.1.2/24 dev a-eth0
ip netns exec sender_b ip addr add 10.0.2.2/24 dev b-eth0

ip netns exec router ip addr add 10.0.1.1/24 dev r-eth0
ip netns exec router ip addr add 10.0.2.1/24 dev r-eth1
ip netns exec router ip addr add 10.0.3.1/24 dev r-eth2

ip netns exec receiver ip addr add 10.0.3.2/24 dev rx-eth0

# 6. Activar las interfaces virtuales.
echo "[6/7] Activando interfaces virtuales..."

ip netns exec sender_a ip link set a-eth0 up
ip netns exec sender_b ip link set b-eth0 up

ip netns exec router ip link set r-eth0 up
ip netns exec router ip link set r-eth1 up
ip netns exec router ip link set r-eth2 up

ip netns exec receiver ip link set rx-eth0 up

# 7. Configurar el enrutamiento IPv4.
echo "[7/7] Configurando enrutamiento..."

ip netns exec router sysctl -w net.ipv4.ip_forward=1

ip netns exec sender_a ip route add default via 10.0.1.1 dev a-eth0
ip netns exec sender_b ip route add default via 10.0.2.1 dev b-eth0
ip netns exec receiver ip route add default via 10.0.3.1 dev rx-eth0

echo ""
echo "=== Topología creada correctamente ==="

ip netns list
