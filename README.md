# Trabajo Práctico Final — Sistemas Operativos y Redes II

## Evaluación experimental del control de congestión TCP: Reno, CUBIC y BBR

**Universidad:** Universidad Nacional de General Sarmiento (UNGS)  
**Asignatura:** Sistemas Operativos y Redes II  
**Tema:** B1 — Control de congestión TCP  
**Autora principal y desarrolladora:** Natalia Cabezas  
**Coautor y director académico:** Benjamín Chuquimango  
**Período académico:** Segundo cuatrimestre  
**Año:** 2026

## 1. Descripción del proyecto

Este trabajo presenta una evaluación experimental de los algoritmos de control
de congestión TCP Reno, CUBIC y BBR bajo diferentes condiciones de latencia,
pérdida de paquetes y competencia por ancho de banda.

Se implementó un laboratorio reproducible mediante espacios de nombres de red
(network namespaces) de Linux, interfaces Ethernet virtuales (veth) y mecanismos
de control de tráfico HTB y NetEm.

El objetivo es comparar el rendimiento de los algoritmos mediante múltiples
métricas e identificar las limitaciones del throughput como criterio único
de evaluación.

## 2. Arquitectura del laboratorio

El laboratorio está compuesto por cuatro espacios de nombres de red:

- sender_a: emisor del flujo TCP principal.
- sender_b: emisor del flujo TCP competidor.
- router: dispositivo de encaminamiento y cuello de botella.
- receiver: receptor de los flujos TCP.

![Topología experimental](04_Diagramas/topologia_experimental.drawio.png)

### Direccionamiento IPv4

| Namespace | Interfaz | Dirección IPv4 |
|---|---|---|
| sender_a | a-eth0 | 10.0.1.2/24 |
| sender_b | b-eth0 | 10.0.2.2/24 |
| router | r-eth0 | 10.0.1.1/24 |
| router | r-eth1 | 10.0.2.1/24 |
| router | r-eth2 | 10.0.3.1/24 |
| receiver | rx-eth0 | 10.0.3.2/24 |

El cuello de botella se implementó sobre la interfaz r-eth2 mediante HTB,
con una capacidad nominal de 20 Mbps, y NetEm para introducir retardo y
pérdida de paquetes.

El retardo del camino inverso se configuró mediante NetEm sobre rx-eth0.

## 3. Entorno experimental

### Máquina anfitriona

- Sistema operativo: Debian 13.
- Procesamiento estadístico: Python 3.13.5.
- Análisis de capturas: Wireshark y TShark.
- Virtualización: Oracle VirtualBox.

### Máquina virtual

- Sistema operativo: Ubuntu Server 24.04 LTS.
- Kernel: 6.8.0-151-generic.
- Arquitectura: x86_64.
- Procesadores virtuales: 2.
- Memoria RAM asignada: 4096 MB.
- Almacenamiento virtual: 40 GB.
- iperf3: versión 3.16.
- iproute2: versión 6.1.0.
- tcpdump: versión 4.99.4.

La implementación de BBR disponible en el kernel utilizado corresponde
a BBRv1, identificada mediante la revisión del código fuente correspondiente.

## 4. Escenarios experimentales

| Escenario | Capacidad nominal | RTT objetivo | Pérdida artificial | Competencia |
|---|---:|---:|---:|---|
| E0 | 20 Mbps | 20 ms | 0 % | No |
| E1 | 20 Mbps | 100 ms | 0 % | No |
| E2 | 20 Mbps | 50 ms | 1 % | No |
| E3 | 20 Mbps | 50 ms | 0 % | Flujo CUBIC |

Los retardos se distribuyeron entre el camino directo y el inverso.
La pérdida artificial del escenario E2 se aplicó en el camino directo.

### Parámetros comunes

| Parámetro | Valor |
|---|---|
| Algoritmos principales | Reno, CUBIC y BBR |
| Repeticiones por combinación | 10 |
| Ejecuciones definitivas | 120 |
| Ejecuciones piloto | 12 |
| Calentamiento | 5 segundos |
| Medición efectiva | 30 segundos |
| Duración nominal del tráfico | 35 segundos |
| Intervalo de medición | 1 segundo |
| Capacidad HTB | 20 Mbps |
| Burst y cburst | 32k |
| Quantum | 1514 bytes |
| Límite de NetEm | 200 paquetes |
| Puerto del flujo principal | 5201 |
| Puerto del flujo competidor | 5202 |

El orden experimental se aleatorizó mediante shuf y se conservó en
un manifiesto CSV.

## 5. Organización del repositorio

    TP_Final_SOR2_B1/
    ├── 01_Consignas/
    ├── 02_Informe/
    ├── 03_Bibliografia/
    ├── 04_Diagramas/
    ├── 05_Evidencias/
    │   ├── Actividad_02_Laboratorio/
    │   ├── Actividad_03_Configuracion_TCP/
    │   ├── Actividad_04_Experimentos/
    │   ├── Actividad_05_Resultados/
    │   └── Actividad_06_Inspeccion_TCP/
    ├── 06_Scripts/
    │   ├── Bash/
    │   └── Python/
    ├── 07_Resultados/
    │   ├── Raw/
    │   ├── Pilot/
    │   ├── Processed/
    │   └── Graficos/
    ├── 08_Capturas_Red/
    │   ├── E0_cubic/
    │   └── E2_cubic/
    ├── .gitignore
    └── README.md

Los resultados originales se conservan separados de los resultados
procesados. Los entornos virtuales de Python y los archivos comprimidos
duplicados se excluyen mediante .gitignore.

### Datos experimentales

| Directorio | Contenido |
|---|---|
| `07_Resultados/Raw/` | 120 ejecuciones definitivas: 4 escenarios, 3 algoritmos y 10 repeticiones por combinación. |
| `07_Resultados/Pilot/` | 12 pruebas piloto: una por combinación de escenario y algoritmo. |
| `07_Resultados/Processed/` | Datos procesados y resúmenes estadísticos en CSV. |
| `07_Resultados/Graficos/` | Gráficos generados mediante el procesamiento estadístico. |
| `08_Capturas_Red/` | Capturas PCAP y registros complementarios de CUBIC en E0 y E2. |

Las pruebas piloto y las dos ejecuciones complementarias de inspección TCP
no forman parte de las 120 ejecuciones definitivas.

## 6. Reproducción del laboratorio

### 6.1. Instalación de herramientas

En una máquina virtual Ubuntu Server, ejecutar:

```bash
sudo apt update

sudo apt install -y \
    iproute2 iputils-ping iperf3 tcpdump ethtool \
    python3 python3-pip python3-venv \
    git jq sysstat util-linux coreutils kmod
```

Se recomienda utilizar una máquina virtual dedicada, ya que los scripts
requieren privilegios administrativos y modifican la configuración de red.

### 6.2. Preparación de los scripts

Desde la raíz del repositorio clonado, ejecutar:

```bash
mkdir -p ~/tcp-lab/scripts/bash
mkdir -p ~/tcp-lab/results/{raw,pilot}
mkdir -p ~/tcp-lab/captures
mkdir -p ~/tcp-lab/logs

cp 06_Scripts/Bash/*.sh ~/tcp-lab/scripts/bash/

chmod +x ~/tcp-lab/scripts/bash/*.sh

cd ~/tcp-lab
```

Esta estructura reproduce la organización utilizada originalmente en
Ubuntu. El script de automatización genera sus resultados dentro del
directorio results del laboratorio.

### 6.3. Construcción de la topología

```bash
sudo bash scripts/bash/setup_topology.sh
```

Verificar los espacios de nombres:

```bash
sudo ip netns list
```

Comprobar la conectividad entre emisores y receptor:

```bash
sudo ip netns exec sender_a ping -c 5 10.0.3.2

sudo ip netns exec sender_b ping -c 5 10.0.3.2
```

### 6.4. Configuración del cuello de botella

```bash
sudo bash scripts/bash/setup_bottleneck.sh
```

Verificar las disciplinas de cola y la clase HTB:

```bash
sudo ip netns exec router tc -s qdisc show dev r-eth2

sudo ip netns exec router tc -d class show dev r-eth2
```

### 6.5. Disponibilidad de algoritmos TCP

```bash
sudo modprobe tcp_bbr

sudo ip netns exec sender_a \
    sysctl net.ipv4.tcp_available_congestion_control
```

Los algoritmos reno, cubic y bbr deben encontrarse disponibles.

Registrar la versión del kernel:

```bash
uname -r
```

La disponibilidad del nombre bbr no identifica por sí sola la versión
del algoritmo implementado.

### 6.6. Configuración de escenarios

Para configurar el escenario de referencia:

```bash
sudo bash scripts/bash/setup_scenario.sh E0
```

Los escenarios disponibles son E0, E1, E2 y E3.

La configuración del escenario E3 establece las condiciones de red.
El flujo competidor es iniciado por el script de experimentación.

Verificar el RTT observado:

```bash
sudo ip netns exec sender_a ping -c 20 10.0.3.2
```

Verificar las disciplinas de cola:

```bash
sudo ip netns exec router tc -s qdisc show dev r-eth2

sudo ip netns exec receiver tc -s qdisc show dev rx-eth0
```

### 6.7. Ejecución piloto

```bash
sudo bash scripts/bash/run_experiments.sh pilot
```

Esta modalidad realiza una ejecución por combinación de escenario y
algoritmo, generando un total de 12 pruebas piloto.

Los resultados se almacenan en:

    ~/tcp-lab/results/pilot/

### 6.8. Experimentación definitiva

```bash
sudo bash scripts/bash/run_experiments.sh full
```

Esta modalidad realiza diez repeticiones por combinación, generando
120 ejecuciones experimentales.

También es posible limitar la cantidad de nuevas ejecuciones de una sesión:

```bash
sudo bash scripts/bash/run_experiments.sh full 10
```

El manifiesto experimental conserva el orden de las pruebas.
Las ejecuciones previamente completadas y validadas pueden omitirse
al reanudar el procedimiento.

Para iniciar una campaña completamente nueva se debe utilizar un
directorio de laboratorio sin resultados experimentales anteriores.

![Procedimiento automatizado](04_Diagramas/Diagrama_procedimiento_automatizado_experimento.drawio.png)

### 6.9. Verificación de resultados

```bash
find ~/tcp-lab/results/raw -name completed.ok | wc -l
```

El resultado esperado para una campaña definitiva completa es 120.

Cada ejecución conserva, entre otros, los siguientes archivos:

- metadata.txt
- scenario_config.txt
- iperf_main.json
- tcp_main.txt
- qdisc_before.txt
- qdisc_after.txt
- completed.ok

En E3 se incluyen adicionalmente:

- iperf_competitor.json
- tcp_competitor.txt

También se conservan el manifiesto experimental y los logs de ejecución
y de los servidores iperf3.

### 6.10. Limpieza del laboratorio

Una vez finalizadas las pruebas y detenidos los procesos experimentales:

```bash
sudo bash scripts/bash/cleanup.sh
```

La limpieza elimina los espacios de nombres utilizados por el laboratorio.

## 7. Procesamiento de los resultados

El procesamiento estadístico puede realizarse directamente sobre los
resultados originales incluidos en este repositorio, sin repetir los
experimentos ni iniciar la máquina virtual.

Desde la raíz del repositorio en Debian:

```bash
sudo apt install -y python3 python3-venv

cd 06_Scripts/Python

python3 -m venv .venv

source .venv/bin/activate

python -m pip install -r requirements.txt

python -m pip check

python analyze_results.py
```

El script utiliza por defecto:

- Entrada: 07_Resultados/Raw/
- Salida CSV: 07_Resultados/Processed/
- Salida gráfica: 07_Resultados/Graficos/

La ejecución anterior regenera los resultados procesados y gráficos.
Para conservarlos intactos, pueden utilizarse directorios alternativos.

Desde la raíz del repositorio:

```bash
06_Scripts/Python/.venv/bin/python \
    06_Scripts/Python/analyze_results.py \
    --raw 07_Resultados/Raw \
    --processed /tmp/sor2_processed \
    --plots /tmp/sor2_graficos
```

Para analizar una nueva campaña experimental, se debe indicar mediante
--raw el directorio que contiene su manifiesto y resultados originales.

### Métricas analizadas

- Goodput recibido.
- Retransmisiones TCP.
- RTT observado.
- Ventana de congestión (CWND).
- Ventana anunciada por el receptor (RWND).
- Variabilidad temporal de la tasa de envío.
- Descartes registrados en las disciplinas de cola.
- Distribución del ancho de banda.
- Índice de equidad de Jain.

El procesamiento identifica la conexión TCP de datos mediante el puerto
local registrado en el JSON de iperf3, excluyendo la conexión de control
de los registros obtenidos mediante ss.

Para las métricas experimentales se calcularon media, mediana, desviación
estándar muestral, mínimo, máximo, coeficiente de variación cuando
corresponde e intervalos de confianza del 95 % mediante la distribución
t de Student.

La unidad de análisis estadístico es cada ejecución experimental.

## 8. Resultados principales

### Goodput medio (Mbps)

| Escenario | Reno | CUBIC | BBR |
|---|---:|---:|---:|
| E0 | 15,146 | 15,096 | 1,236 |
| E1 | 12,959 | 12,450 | 2,151 |
| E2 | 1,555 | 1,510 | 1,436 |
| E3 | 6,589 | 7,357 | 2,602 |

![Goodput medio](07_Resultados/Graficos/01_goodput.png)

### Retransmisiones

![Retransmisiones TCP](07_Resultados/Graficos/02_retransmisiones.png)

### Latencia observada

![RTT medio](07_Resultados/Graficos/03_rtt.png)

### Competencia y equidad

| Algoritmo principal | Goodput principal (Mbps) | Goodput competidor (Mbps) | Índice de Jain medio |
|---|---:|---:|---:|
| Reno | 6,589 | 8,454 | 0,964 |
| CUBIC | 7,357 | 7,454 | 0,997 |
| BBR | 2,602 | 10,075 | 0,726 |

![Competencia por ancho de banda](07_Resultados/Graficos/06_competencia.png)

![Equidad entre flujos](07_Resultados/Graficos/07_equidad.png)

Los resultados muestran que un mayor goodput no implica necesariamente
una menor latencia y que el comportamiento de los algoritmos depende
de las condiciones experimentales.

### Ventanas TCP e interpretación de los resultados

En E0 y E1, Reno y CUBIC alcanzaron un goodput medio superior al de BBRv1.
En E2, los tres algoritmos presentaron valores de goodput próximos entre sí.
En E3, CUBIC frente a CUBIC obtuvo el mayor índice medio de equidad de Jain.

En E0, BBRv1 presentó el menor RTT medio y no registró retransmisiones
durante el período efectivo de medición, aunque su goodput fue reducido.
La cantidad de retransmisiones debe interpretarse considerando también
el volumen de datos transmitidos.

En E2, Reno y CUBIC redujeron considerablemente su CWND respecto de E0.
BBRv1 presentó una CWND media superior a la de ambos en E2, sin obtener
una ventaja de goodput. La CWND debe interpretarse junto con la RWND,
el RTT y las condiciones de transmisión.

El rendimiento inferior al esperado de BBRv1 se limita a las condiciones
estudiadas y no permite generalizar los resultados a otras implementaciones
o versiones de BBR.

## 9. Inspección del protocolo TCP

Se realizaron dos ejecuciones complementarias con CUBIC en los
escenarios E0 y E2, utilizando tcpdump, Wireshark y ss.

Se analizaron:

- Establecimiento de la conexión TCP.
- Números de secuencia y reconocimientos acumulativos.
- Reconocimientos duplicados y retransmisiones.
- Evolución de la ventana de congestión.
- Diferencias entre CWND y RWND.

Las capturas originales y sus registros complementarios se encuentran
en [08_Capturas_Red](08_Capturas_Red/).

Estas ejecuciones no forman parte de las 120 utilizadas en el
procesamiento estadístico definitivo.

## 10. Limitaciones experimentales

- Diferencias entre los RTT configurados y los RTT observados.
- Influencia potencial de la temporización del entorno virtualizado.
- Rendimiento inferior al esperado y elevada variabilidad de BBRv1.
- Ausencia de un escenario de referencia con RTT de 50 ms, sin pérdida
  y sin competencia, que permita aislar el efecto del tráfico competidor.
- Tamaño muestral limitado a diez repeticiones por combinación.
- Alcance restringido a las condiciones y versiones implementadas.

Los resultados no deben interpretarse como una clasificación universal
de los algoritmos TCP. La reproducción del procedimiento tampoco
garantiza valores numéricos idénticos en otros entornos.

## 11. Informe y documentación

- [Informe final](02_Informe/)
- [Consignas](01_Consignas/)
- [Bibliografía y código fuente de referencia](03_Bibliografia/)
- [Diagramas editables](04_Diagramas/)
- [Evidencias experimentales](05_Evidencias/)
- [Scripts del laboratorio](06_Scripts/)
- [Resultados originales](07_Resultados/Raw/)
- [Resultados procesados](07_Resultados/Processed/)
- [Gráficos complementarios](07_Resultados/Graficos/)

Las referencias bibliográficas completas y el análisis detallado de
los resultados se encuentran en el informe final.

## 12. Referencias principales

- RFC 5681 — TCP Congestion Control:
  https://doi.org/10.17487/RFC5681
- RFC 9438 — CUBIC for Fast and Long-Distance Networks:
  https://doi.org/10.17487/RFC9438
- Cardwell et al. (2016) — BBR: Congestion-Based Congestion Control:
  https://doi.org/10.1145/3012426.3022184

## 13. Autores y contexto académico

- **Natalia Cabezas:** autora principal y desarrolladora.
- **Benjamín Chuquimango:** coautor y director académico.
- **Institución:** Universidad Nacional de General Sarmiento (UNGS), 2026.
- **Contexto académico:** Trabajo Final de Sistemas Operativos y Redes 2,
  segundo cuatrimestre de 2026.

## 14. Estado y licencia

- **Estado:** repositorio institucional privado, en revisión técnica y académica.
- **Licencia:** pendiente de definición.

---

Trabajo académico realizado en el marco de Sistemas Operativos y
Redes II, Universidad Nacional de General Sarmiento, 2026.
