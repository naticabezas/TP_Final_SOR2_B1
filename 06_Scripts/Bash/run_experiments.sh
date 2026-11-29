#!/usr/bin/env bash

set -euo pipefail
umask 022

# ============================================================
# TP Final SOR II - B1
# Ejecución automatizada de experimentos TCP
# ============================================================

# 1. Parámetros generales

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

DURATION=30
WARMUP=5
INTERVAL=1
PAUSE=5

RECEIVER_IP="10.0.3.2"
PORT_MAIN=5201
PORT_COMPETITOR=5202

SCENARIOS=(E0 E1 E2 E3)
ALGORITHMS=(reno cubic bbr)

MODE="${1:-}"
MAX_RUNS="${2:-0}"

SERVER_MAIN_PID=""
SERVER_COMP_PID=""
CLIENT_MAIN_PID=""
CLIENT_COMP_PID=""
MONITOR_PID=""

# 2. Validación de argumentos

if [[ $EUID -ne 0 ]]; then
    echo "Error: ejecutar el script con sudo."
    exit 1
fi

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Uso: sudo $0 {pilot|full} [max_ejecuciones]"
    exit 1
fi

case "$MODE" in
    pilot)
        REPETITIONS=1
        RESULTS_DIR="$LAB_DIR/results/pilot"
        ;;
    full)
        REPETITIONS=10
        RESULTS_DIR="$LAB_DIR/results/raw"
        ;;
    *)
        echo "Error: modo no válido."
        echo "Modos disponibles: pilot, full"
        exit 1
        ;;
esac

if [[ ! "$MAX_RUNS" =~ ^(0|[1-9][0-9]*)$ ]]; then
    echo "Error: max_ejecuciones debe ser un entero no negativo."
    exit 1
fi

TOTAL_RUNS=$(( ${#SCENARIOS[@]} * ${#ALGORITHMS[@]} * REPETITIONS ))

mkdir -p "$RESULTS_DIR"

MANIFEST="$RESULTS_DIR/manifest.csv"
EXECUTION_LOG="$RESULTS_DIR/execution.log"

# Impedir ejecuciones simultáneas del script

exec 9>"$LAB_DIR/results/.experiment.lock"

if ! flock -n 9; then
    echo "Error: ya existe una ejecución experimental activa."
    exit 1
fi

# 3. Funciones auxiliares

log() {
    printf '[%s] %s\n' "$(date -Iseconds)" "$*" \
        | tee -a "$EXECUTION_LOG"
}

stop_process() {
    local pid="${1:-}"

    if [[ -n "$pid" ]]; then
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
        fi

        wait "$pid" 2>/dev/null || true
    fi
}

cleanup_processes() {
    stop_process "$MONITOR_PID"
    stop_process "$CLIENT_MAIN_PID"
    stop_process "$CLIENT_COMP_PID"
    stop_process "$SERVER_MAIN_PID"
    stop_process "$SERVER_COMP_PID"
}

trap cleanup_processes EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 4. Verificación del laboratorio

check_environment() {

    log "Verificando infraestructura experimental..."

    local command
    local ns
    local algorithm
    local available
    local allowed

    for command in ip tc ss iperf3 jq shuf flock timeout; do
        if ! command -v "$command" >/dev/null 2>&1; then
            log "Error: herramienta no disponible: $command"
            return 1
        fi
    done

    for ns in sender_a sender_b router receiver; do
        if ! ip netns exec "$ns" true 2>/dev/null; then
            log "Error: namespace inexistente: $ns"
            return 1
        fi
    done

    if ! ip netns exec router tc class show dev r-eth2 \
        | grep 'class htb 1:10' >/dev/null; then

        log "Error: cuello de botella no configurado."
        return 1
    fi

    modprobe tcp_bbr

    for ns in sender_a sender_b; do

        available="$(ip netns exec "$ns" sysctl -n \
            net.ipv4.tcp_available_congestion_control)"

        allowed="$(ip netns exec "$ns" sysctl -n \
            net.ipv4.tcp_allowed_congestion_control)"

        for algorithm in "${ALGORITHMS[@]}"; do

            if [[ " $available " != *" $algorithm "* ]] ||
               [[ " $allowed " != *" $algorithm "* ]]; then

                log "Error: algoritmo no habilitado: $algorithm en $ns"
                return 1
            fi

        done
    done

    if [[ -n "$(ip netns exec receiver ss -Hltn \
        '( sport = :5201 or sport = :5202 )')" ]]; then

        log "Error: los puertos de iperf3 están ocupados."
        return 1
    fi

    log "Infraestructura verificada correctamente."
}

# 5. Generación del manifiesto experimental

create_manifest() {

    if [[ -f "$MANIFEST" ]]; then
        log "Se conserva el orden experimental existente."
        return
    fi

    local scenario
    local algorithm
    local rep

    {
        echo "order,scenario,algorithm,repetition"

        {
            for scenario in "${SCENARIOS[@]}"; do
                for algorithm in "${ALGORITHMS[@]}"; do
                    for ((rep=1; rep<=REPETITIONS; rep++)); do

                        printf '%s,%s,%02d\n' \
                            "$scenario" "$algorithm" "$rep"

                    done
                done
            done
        } | shuf | awk '{print NR "," $0}'

    } > "$MANIFEST.tmp"

    mv "$MANIFEST.tmp" "$MANIFEST"

    log "Manifiesto generado: $TOTAL_RUNS ejecuciones."
}

# 6. Administración de servidores iperf3

start_servers() {

    log "Iniciando servidores iperf3..."

    ip netns exec receiver iperf3 \
        -s -B "$RECEIVER_IP" -p "$PORT_MAIN" \
        >> "$RESULTS_DIR/server_main.log" 2>&1 &

    SERVER_MAIN_PID=$!

    ip netns exec receiver iperf3 \
        -s -B "$RECEIVER_IP" -p "$PORT_COMPETITOR" \
        >> "$RESULTS_DIR/server_competitor.log" 2>&1 &

    SERVER_COMP_PID=$!

    sleep 1

    kill -0 "$SERVER_MAIN_PID"
    kill -0 "$SERVER_COMP_PID"

    for port in "$PORT_MAIN" "$PORT_COMPETITOR"; do

        if [[ -z "$(ip netns exec receiver ss -Hltn \
            "( sport = :$port )")" ]]; then

            log "Error: servidor no disponible en puerto $port."
            return 1
        fi

    done

    log "Servidores iniciados correctamente."
}

# 7. Registro de estadísticas de las colas

save_qdisc() {

    local output="$1"

    {
        date -Iseconds

        echo "=== Cola de ida ==="
        ip netns exec router tc -s qdisc show dev r-eth2

        echo "=== Clase HTB ==="
        ip netns exec router tc -d class show dev r-eth2

        echo "=== Cola de vuelta ==="
        ip netns exec receiver tc -s qdisc show dev rx-eth0

    } > "$output"
}

# 8. Monitoreo periódico de conexiones TCP

monitor_tcp() {

    local scenario="$1"
    local run_dir="$2"
    local main_pid="$3"
    local comp_pid="$4"

    while kill -0 "$main_pid" 2>/dev/null ||
          { [[ -n "$comp_pid" ]] &&
            kill -0 "$comp_pid" 2>/dev/null; }; do

        {
            echo "=== $(date -Iseconds) ==="
            echo "timestamp_epoch=$(date +%s.%N)"

            ip netns exec sender_a ss -tin \
                state established "( dport = :$PORT_MAIN )"

            echo ""

        } >> "$run_dir/tcp_main.txt"

        if [[ "$scenario" == "E3" ]]; then

            {
                echo "=== $(date -Iseconds) ==="
                echo "timestamp_epoch=$(date +%s.%N)"

                ip netns exec sender_b ss -tin \
                    state established "( dport = :$PORT_COMPETITOR )"

                echo ""

            } >> "$run_dir/tcp_competitor.txt"

        fi

        sleep "$INTERVAL"

    done
}

# 9. Validación de resultados JSON

validate_json() {

    local file="$1"
    local algorithm="$2"
    local port="$3"

    [[ -s "$file" ]] || return 1

    jq -e \
        --arg algorithm "$algorithm" \
        --argjson duration "$DURATION" \
        --argjson warmup "$WARMUP" \
        --argjson port "$port" '

        (.error == null) and

        (.start.test_start.protocol == "TCP") and

        (.start.test_start.num_streams == 1) and

        (.start.test_start.duration == $duration) and

        (.start.test_start.omit == $warmup) and

        (.start.connected | length == 1) and

        (.start.connected[0].remote_port == $port) and

        (.end.sender_tcp_congestion == $algorithm) and

        (.end.sum_received.bits_per_second > 0) and

        (.end.sum_received.seconds >= ($duration - 1)) and

        (.end.sum_sent.retransmits | type == "number") and

        ([.intervals[].sum |
            select(.omitted == false)] | length > 0)

        ' "$file" >/dev/null
}

# 10. Verificación del algoritmo efectivo mediante ss

validate_tcp() {

    local json_file="$1"
    local tcp_file="$2"
    local algorithm="$3"
    local source_port

    [[ -s "$tcp_file" ]] || return 1

    source_port="$(jq -er \
        '.start.connected[0].local_port' "$json_file")" \
        || return 1

    awk -v port="$source_port" -v algo="$algorithm" '

        $3 ~ (":" port "$") {
            if (getline > 0) {
                if ($1 == algo) {
                    found = 1
                } else {
                    mismatch = 1
                }
            }
        }

        END {
            exit !(found && !mismatch)
        }

    ' "$tcp_file"
}

# 11. Verificación de una ejecución completa

validate_run() {

    local scenario="$1"
    local algorithm="$2"
    local run_dir="$3"

    [[ -s "$run_dir/metadata.txt" ]] || return 1
    [[ -s "$run_dir/qdisc_before.txt" ]] || return 1
    [[ -s "$run_dir/qdisc_after.txt" ]] || return 1

    validate_json \
        "$run_dir/iperf_main.json" \
        "$algorithm" "$PORT_MAIN" || return 1

    validate_tcp \
        "$run_dir/iperf_main.json" \
        "$run_dir/tcp_main.txt" \
        "$algorithm" || return 1

    if [[ "$scenario" == "E3" ]]; then

        validate_json \
            "$run_dir/iperf_competitor.json" \
            cubic "$PORT_COMPETITOR" || return 1

        validate_tcp \
            "$run_dir/iperf_competitor.json" \
            "$run_dir/tcp_competitor.txt" \
            cubic || return 1

    fi
}

# 12. Ejecución de un experimento individual

run_experiment() {

    local order="$1"
    local scenario="$2"
    local algorithm="$3"
    local rep="$4"

    local run_dir
    local main_status=0
    local comp_status=0
    local monitor_status=0

    run_dir="$RESULTS_DIR/$scenario/$algorithm/rep_$rep"

    # Conservar intentos anteriores incompletos o inválidos

    if [[ -d "$run_dir" ]]; then

        local archive_dir

        archive_dir="$RESULTS_DIR/incomplete/$scenario/$algorithm"

        mkdir -p "$archive_dir"

        mv "$run_dir" \
            "$archive_dir/rep_${rep}_$(date +%Y%m%d_%H%M%S_%N)"

    fi

    mkdir -p "$run_dir"

    log "[$order/$TOTAL_RUNS] $scenario - $algorithm - rep_$rep"

    # Aplicar condiciones de red

    "$SCRIPT_DIR/setup_scenario.sh" "$scenario" \
        > "$run_dir/scenario_config.txt" 2>&1

    # Registrar metadatos

    {
        echo "order=$order"
        echo "scenario=$scenario"
        echo "algorithm=$algorithm"
        echo "repetition=$rep"
        echo "mode=$MODE"
        echo "kernel=$(uname -r)"
        echo "duration=$DURATION"
        echo "warmup=$WARMUP"
        echo "sampling_interval=$INTERVAL"
        echo "pause=$PAUSE"
        echo "main_port=$PORT_MAIN"

        if [[ "$scenario" == "E3" ]]; then
            echo "competitor_algorithm=cubic"
            echo "competitor_port=$PORT_COMPETITOR"
        else
            echo "competitor_algorithm=none"
        fi

    } > "$run_dir/metadata.txt"

    save_qdisc "$run_dir/qdisc_before.txt"

    echo "start=$(date -Iseconds)" \
        >> "$run_dir/metadata.txt"

    echo "start_epoch=$(date +%s.%N)" \
        >> "$run_dir/metadata.txt"

    # Flujo TCP principal

    timeout 60s ip netns exec sender_a iperf3 \
        -c "$RECEIVER_IP" -p "$PORT_MAIN" \
        -C "$algorithm" \
        -t "$DURATION" -O "$WARMUP" \
        -i "$INTERVAL" -J \
        > "$run_dir/iperf_main.json" \
        2> "$run_dir/iperf_main.stderr" &

    CLIENT_MAIN_PID=$!

    # Flujo competidor únicamente en E3

    if [[ "$scenario" == "E3" ]]; then

        timeout 60s ip netns exec sender_b iperf3 \
            -c "$RECEIVER_IP" -p "$PORT_COMPETITOR" \
            -C cubic \
            -t "$DURATION" -O "$WARMUP" \
            -i "$INTERVAL" -J \
            > "$run_dir/iperf_competitor.json" \
            2> "$run_dir/iperf_competitor.stderr" &

        CLIENT_COMP_PID=$!

    fi

    # Monitoreo concurrente

    monitor_tcp \
        "$scenario" "$run_dir" \
        "$CLIENT_MAIN_PID" "$CLIENT_COMP_PID" &

    MONITOR_PID=$!

    # Esperar la finalización de las transmisiones

    wait "$CLIENT_MAIN_PID" || main_status=$?
    CLIENT_MAIN_PID=""

    if [[ -n "$CLIENT_COMP_PID" ]]; then
        wait "$CLIENT_COMP_PID" || comp_status=$?
        CLIENT_COMP_PID=""
    fi

    wait "$MONITOR_PID" || monitor_status=$?
    MONITOR_PID=""

    save_qdisc "$run_dir/qdisc_after.txt"

    {
        echo "end=$(date -Iseconds)"
        echo "end_epoch=$(date +%s.%N)"
        echo "main_exit_status=$main_status"
        echo "competitor_exit_status=$comp_status"
        echo "monitor_exit_status=$monitor_status"

    } >> "$run_dir/metadata.txt"

    if (( main_status != 0 ||
          comp_status != 0 ||
          monitor_status != 0 )); then

        log "Error: proceso experimental finalizado incorrectamente."
        return 1
    fi

    # Validar antes de marcar como completado

    if ! validate_run "$scenario" "$algorithm" "$run_dir"; then
        log "Error: resultados experimentales inválidos."
        return 1
    fi

    local goodput
    local retransmissions

    goodput="$(jq -r \
        '.end.sum_received.bits_per_second / 1000000' \
        "$run_dir/iperf_main.json")"

    retransmissions="$(jq -r \
        '.end.sum_sent.retransmits' \
        "$run_dir/iperf_main.json")"

    printf 'Goodput: %.3f Mbps | Retransmisiones: %s\n' \
        "$goodput" "$retransmissions" \
        | tee -a "$EXECUTION_LOG"

    date -Iseconds > "$run_dir/completed.ok"

    log "Ejecución completada y validada."

    sleep "$PAUSE"
}

# 13. Programa principal

log "=== Inicio de sesión experimental ==="
log "Modo: $MODE"
log "Kernel: $(uname -r)"
log "Ejecuciones previstas: $TOTAL_RUNS"
log "Directorio: $RESULTS_DIR"

check_environment
create_manifest
start_servers

COMPLETED=0
EXECUTED=0
SKIPPED=0

while IFS=, read -r order scenario algorithm rep; do

    RUN_DIR="$RESULTS_DIR/$scenario/$algorithm/rep_$rep"

    if [[ -f "$RUN_DIR/completed.ok" ]] &&
       validate_run "$scenario" "$algorithm" "$RUN_DIR"; then

        log "[$order/$TOTAL_RUNS] Ejecución existente validada."

        SKIPPED=$((SKIPPED + 1))
        COMPLETED=$((COMPLETED + 1))

        continue
    fi

    if (( MAX_RUNS > 0 && EXECUTED >= MAX_RUNS )); then
        log "Límite de ejecuciones de esta sesión alcanzado."
        break
    fi

    run_experiment "$order" "$scenario" "$algorithm" "$rep"

    EXECUTED=$((EXECUTED + 1))
    COMPLETED=$((COMPLETED + 1))

done < <(tail -n +2 "$MANIFEST")

log "=== Resumen de la sesión ==="
log "Ejecuciones nuevas: $EXECUTED"
log "Ejecuciones anteriores conservadas: $SKIPPED"
log "Ejecuciones completas recorridas: $COMPLETED/$TOTAL_RUNS"
log "=== Sesión experimental finalizada ==="
