#!/usr/bin/env bash

set -euo pipefail

# Verificar permisos de ejecución.
if [[ $EUID -ne 0 ]]; then
    echo "Error: ejecutar el script con sudo."
    exit 1
fi

# Verificar que se recibió un escenario.
if [[ $# -ne 1 ]]; then
    echo "Uso: sudo $0 {E0|E1|E2|E3}"
    exit 1
fi

escenario="${1^^}"

# Definir los parámetros de cada escenario.
case "$escenario" in
    E0)
        delay="10ms"
        loss="0%"
        rtt="20ms"
        competencia="No"
        ;;
    E1)
        delay="50ms"
        loss="0%"
        rtt="100ms"
        competencia="No"
        ;;
    E2)
        delay="25ms"
        loss="1%"
        rtt="50ms"
        competencia="No"
        ;;
    E3)
        delay="25ms"
        loss="0%"
        rtt="50ms"
        competencia="TCP CUBIC"
        ;;
    *)
        echo "Error: escenario no válido."
        echo "Escenarios disponibles: E0, E1, E2 y E3."
        exit 1
        ;;
esac

echo "=== Configuración del escenario $escenario ==="

# Verificar las interfaces necesarias.
echo "[1/4] Verificando infraestructura..."

if ! ip netns exec router ip link show dev r-eth2 \
    >/dev/null 2>&1; then
    echo "Error: no se encuentra router / r-eth2."
    echo "Ejecutar setup_topology.sh previamente."
    exit 1
fi

if ! ip netns exec receiver ip link show dev rx-eth0 \
    >/dev/null 2>&1; then
    echo "Error: no se encuentra receiver / rx-eth0."
    exit 1
fi

# Verificar la existencia del cuello de botella.
if ! ip netns exec router tc class show dev r-eth2 |
    grep -q 'class htb 1:10'; then
    echo "Error: no se encuentra la clase HTB 1:10."
    echo "Ejecutar setup_bottleneck.sh previamente."
    exit 1
fi

# Configurar el sentido de ida.
echo "[2/4] Configurando retardo y pérdida de ida..."

ip netns exec router tc qdisc change dev r-eth2 \
    parent 1:10 handle 10: netem \
    limit 200 delay "$delay" loss "$loss"

# Configurar el sentido de vuelta.
echo "[3/4] Configurando retardo de vuelta..."

ip netns exec receiver tc qdisc replace dev rx-eth0 \
    root handle 20: netem \
    limit 200 delay "$delay" loss 0%

# Mostrar la configuración resultante.
echo "[4/4] Verificando configuración final..."

echo ""
echo "=== Parámetros del escenario ==="
echo "Escenario: $escenario"
echo "RTT objetivo: $rtt"
echo "Retardo de ida: $delay"
echo "Retardo de vuelta: $delay"
echo "Pérdida artificial de ida: $loss"
echo "Pérdida artificial de vuelta: 0%"
echo "Tráfico competidor requerido: $competencia"

echo ""
echo "=== Disciplina de cola de ida ==="
ip netns exec router tc -s qdisc show dev r-eth2

echo ""
echo "=== Clase HTB ==="
ip netns exec router tc -d class show dev r-eth2

echo ""
echo "=== Disciplina de cola de vuelta ==="
ip netns exec receiver tc -s qdisc show dev rx-eth0

echo ""
echo "=== Escenario $escenario configurado correctamente ==="
