<!--
Suridata documentation
FILE: README.md
-->

# [Suridata](https://github.com/maravento)

[![status-beta](https://img.shields.io/badge/status-beta-magenta.svg)](https://github.com/maravento/vault)

<!-- markdownlint-disable MD033 -->

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Proxies and DNS filters only control traffic that passes through them, and connections such as BitTorrent DHT, TOR, Web3, blockchain and circumvention tools exist that bypass both controls. To cover these network blind spots, companies incorporate intrusion detection and prevention systems (IDS/IPS); however, these require deep packet inspection, which can consume substantial resources that small and medium-sized networks lack.</p>
      <p>Suridata combines Suricata detection in IDS mode on a copy of the traffic with iptables/ipset-based blocking rules. The administrator reviews the alerts in Evebox to choose which to include in blocking or exclusion.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>Los proxies y filtros DNS solo controlan el tráfico que pasa por ellos y existen conexiones como BitTorrent DHT, TOR, Web3, blockchain y herramientas de evasión (circumvention), que evitan ambos controles. Las empresas, para cubrir estos puntos ciegos en la red, incorporan sistemas de detección y prevención de intrusiones (IDS/IPS); sin embargo, estos requieren de inspección profunda de paquetes, que puede consumir muchos recursos de los cuales carecen las redes pequeñas y medianas.</p>
      <p>Suridata combina la detección de Suricata en modo IDS sobre una copia del tráfico con reglas de bloqueo mediante iptables/ipset. El administrador consulta las alertas en el visor Evebox para elegir cuáles incorpora al bloqueo o a la exclusión.</p>
    </td>
  </tr>
</table>

## REQUIREMENTS

---

### Compatibility

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Only tested on Ubuntu 24.04/26.04 LTS. Other versions or distributions are not tested and are used at your own risk.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>Solo probado en Ubuntu 24.04/26.04 LTS. Otras versiones o distribuciones no están probadas y se usan bajo tu responsabilidad.</p>
    </td>
  </tr>
</table>

### Network

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Installation and update require the following:</p>
      <ul>
        <li>At least one interface must have an UP link and configured global IPv4. With several eligible interfaces, WAN and LAN must be distinct.</li>
        <li>Internet access is required for package installation, EveBox repository access, and rule downloads.</li>
      </ul>
      <p>The operation continues if the applicable requirements above are met; otherwise, it aborts.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>La instalación y actualización requieren lo siguiente:</p>
      <ul>
        <li>Al menos una interfaz debe tener enlace UP e IPv4 global configurada. Con varias interfaces válidas, WAN y LAN deben ser distintas.</li>
        <li>Se requiere Internet para instalar paquetes, acceder al repositorio EveBox y descargar reglas.</li>
      </ul>
      <p>La operación continúa si se cumplen los requisitos anteriores que correspondan; de lo contrario, aborta.</p>
    </td>
  </tr>
</table>

### Software

| Component | Description | Descripción |
|---|---|---|
| System | Ubuntu with Bash, APT, systemd, and root privileges. | Ubuntu con Bash, APT, systemd y permisos root. |
| Packages | The installer installs missing Suricata, suricata-update, jq, ipset, iptables, ulogd2, Python 3, curl, ca-certificates, zip, unzip, logrotate, cron, iproute2, grep, coreutils, findutils, util-linux, sed, libc-bin, diffutils, and systemd packages. | El instalador agrega los paquetes faltantes Suricata, suricata-update, jq, ipset, iptables, ulogd2, Python 3, curl, ca-certificates, zip, unzip, logrotate, cron, iproute2, grep, coreutils, findutils, util-linux, sed, libc-bin, diffutils y systemd. |
| EveBox | Required component, installed from its external repository; installation or service failures abort setup. | Componente obligatorio, instalado desde su repositorio externo; los fallos de instalación o servicio abortan el instalador. |
| Fresh installation | An installed Suridata (`/etc/suricata/suridata.sh`) prevents fresh installation. Existing Suricata or EveBox configuration is reused after confirmation. Installed Snort also prevents installation. | Suridata instalado (`/etc/suricata/suridata.sh`) impide una instalación nueva. La configuración existente de Suricata o EveBox se reutiliza tras confirmar. Snort instalado también impide instalar. |

## REPOSITORY STRUCTURE

---

```text
suridata/                            # repository root
├── README.md                        # project documentation
├── surisetup.sh                     # installer, updater and uninstaller
├── data/                            # initial data templates
│   ├── allowsuri.txt                # deployed to: /etc/suricata/acl/allowsuri.txt [0600 root:root]
│   ├── blocksuri.txt                # deployed to: /etc/suricata/acl/blocksuri.txt [0600 root:root]
│   ├── disable.conf                 # deployed to: /etc/suricata/data/disable.conf [0600 root:root]
│   └── drop.conf                    # deployed to: /etc/suricata/data/drop.conf [0600 root:root]
└── install/                         # scripts and EveBox templates
    ├── evebox.service               # deployed to: /etc/systemd/system/evebox.service [0644 root:root]
    ├── evebox.yaml                  # deployed to: /etc/evebox/evebox.yaml [0644 root:root]
    ├── suridataenv.sh               # deployed to: /etc/suricata/suridataenv.sh [0750 root:root]
    ├── suribk.sh                    # deployed to: /etc/suricata/suribk.sh [0750 root:root]
    ├── suricataclean.sh             # deployed to: /etc/suricata/suricataclean.sh [0750 root:root]
    ├── suricataupdate.sh            # deployed to: /etc/suricata/suricataupdate.sh [0750 root:root]
    └── suridata.sh                  # deployed to: /etc/suricata/suridata.sh [0750 root:root]
```

### Additional Installed Paths

```text
etc/
├── bak/
│   └── suridata/                    # configuration backups [0700 root:root]
├── cron.d/
│   ├── suridata                     # scheduled tasks [0644 root:root]
│   └── suridata.lock                # cron writer lock [0600 root:root]
├── evebox/                          # configuration directory, observed [0755 root:root]
├── logrotate.d/
│   └── suridata                     # project log rotation [0644 root:root]
└── suricata/                        # Suricata configuration directory, observed [0755 root:root]
    ├── acl/                         # project ACL directory [0700 root:root]
    │   ├── allowsuri.txt            # administrator allow list [0600 root:root]
    │   ├── blocksuri.txt            # blocked IP list [0600 root:root]
    │   └── dns.txt                  # optional DNS allow list, added by the administrator [0600 root:root]
    ├── data/                        # project configuration directory [0700 root:root]
    │   ├── disable.conf             # disabled rules [0600 root:root]
    │   ├── drop.conf                # rules that block IPs [0600 root:root]
    │   └── suridata.env             # generated configuration [0640 root:root]
    └── suricata.yaml                # Suricata configuration, observed [0644 root:root]

var/
└── log/
    └── suridata.log                 # project log [0640 root:root]
```

## HOW TO USE

---

### Installer

```bash
git clone --depth=1 https://github.com/maravento/vault.git
cd vault/suridata

# or

wget -qO gitfolder.py https://raw.githubusercontent.com/maravento/vault/master/scripts/python/gitfolder.py
chmod +x gitfolder.py
python3 gitfolder.py https://github.com/maravento/vault/suridata
cd suridata

# Install
sudo bash surisetup.sh --install

# Update
sudo bash surisetup.sh --update

# Uninstall
sudo bash surisetup.sh --uninstall

# Status
sudo bash surisetup.sh --status

# Interactive menu
sudo bash surisetup.sh

# Help
sudo bash surisetup.sh --help   # or -h
```

| Command | Description | Descripción |
|---|---|---|
| `sudo bash surisetup.sh --install` | Install taking one IPv4 interface automatically as the LAN, or select WAN/LAN when several are eligible. | Instala tomando automáticamente una interfaz IPv4 como la LAN o selecciona WAN/LAN cuando existen varias válidas. |
| `sudo bash surisetup.sh --update` | Back up and refresh the installed project. | Respalda y actualiza el proyecto instalado. |
| `sudo bash surisetup.sh --uninstall` | Remove the project and its data after two confirmations. | Elimina el proyecto y sus datos después de dos confirmaciones. |
| `sudo bash surisetup.sh --status` | Inspect configuration, services, backups, blocklist, and firewall state. | Consulta configuración, servicios, respaldos, lista y estado del cortafuegos. |
| `sudo bash surisetup.sh` | Open the menu; Enter selects Exit. | Abre el menú; Enter selecciona Exit. |
| `sudo bash surisetup.sh --help` | Display accepted actions. | Muestra las acciones aceptadas. |

### Unattended installation

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">Replace the example interfaces before running. The LAN network and mask come from its configured IPv4/prefix. Use <code>SURIDATA_SERVER_IP</code> to select an existing address when LAN has several. Supplied selections are validated and reused. With several candidates, a missing WAN or LAN selection is requested interactively; a single LAN candidate needs no WAN. Optionally, <code>SURIDATA_SERV_SUBNET</code> states the expected LAN network; the installation aborts if it differs from the configured LAN.</td>
    <td style="width: 50%; vertical-align: top;">Sustituye las interfaces del ejemplo. La red y máscara LAN proceden de su IPv4/prefijo configurados. Utiliza <code>SURIDATA_SERVER_IP</code> para elegir una dirección existente cuando LAN tenga varias. Las selecciones proporcionadas se validan y reutilizan. Con varias candidatas, una selección WAN o LAN no proporcionada se solicita de forma interactiva; una candidata LAN única no necesita WAN. Opcionalmente, <code>SURIDATA_SERV_SUBNET</code> indica la red LAN esperada; la instalación aborta si difiere de la LAN configurada.</td>
  </tr>
</table>

```bash
sudo env SURIDATA_WAN_IFACE=enp1s0 SURIDATA_LAN_IFACE=enp2s0 \
  SURIDATA_SERVER_IP=192.168.0.1 bash surisetup.sh --install
```

### Operational commands

| Command | Description | Descripción |
|---|---|---|
| `sudo bash /etc/suricata/suridata.sh` | Process alerts and refresh firewall blocks. | Procesa alertas y actualiza bloqueos. |
| `sudo bash /etc/suricata/suricataupdate.sh` | Stop Suricata and EveBox, update selected rules, then start both services. If the update fails, start both services again and abort. | Detiene Suricata y EveBox, actualiza las reglas seleccionadas e inicia ambos servicios. Si la actualización falla, vuelve a iniciar ambos servicios y aborta. |
| `sudo bash /etc/suricata/suribk.sh` | Create a configuration backup. | Crea un respaldo de configuración. |
| `sudo bash /etc/suricata/suribk.sh --install` | Register the monthly backup task. | Registra el respaldo mensual. |
| `sudo bash /etc/suricata/suribk.sh --uninstall` | Remove the backup task; keep archives. | Elimina la tarea de respaldo; conserva los archivos. |
| `sudo bash /etc/suricata/suribk.sh --restore` | Restore a backup chosen from the list. | Restaura una copia elegida de la lista. |
| `sudo bash /etc/suricata/suricataclean.sh` | Clear Suricata logs and EveBox event history. | Borra registros Suricata e historial de eventos EveBox. |

> **⚠️ WARNING -- History cleanup:** The installer schedules monthly cleanup in `/etc/cron.d/suridata`. Cleanup clears Suricata event logs and deletes compressed logs, EveBox event databases, and bookmarks. Manual execution performs the same cleanup. `suribk.sh` does not back up these logs or event databases. Export any history you need before the scheduled or manual cleanup.
>
> **⚠️ WARNING -- Limpieza del historial:** El instalador programa una limpieza mensual en `/etc/cron.d/suridata`. La limpieza vacía registros de eventos Suricata. Elimina registros comprimidos, bases de eventos EveBox y marcadores. La ejecución manual realiza la misma limpieza. `suribk.sh` no respalda estos registros ni las bases de eventos. Exporta el historial necesario antes de la limpieza mensual o manual.

## SCOPE

---

| SCOPE | ALCANCE |
|---|---|
| <ul> <li>Audit the computer's connections using one active IPv4 interface. Take that interface as the inspected LAN automatically, with no WAN.</li> <li>Inspect traffic on the selected LAN interface with a distinct WAN interface. Select both when several active IPv4 interfaces are available.</li> <li>Use the selected interface's actual IPv4 prefix and exclude configured LAN/WAN networks.</li> <li>Run Suricata as an IDS and use EveBox to inspect and analyze its alerts. Both components are required.</li> <li>The administrator maintains the selections in <code>drop.conf</code> and <code>disable.conf</code>; scheduled updates apply them.</li> <li>Build an external IPv4 destination list from selected alerts and apply it through ipset/iptables on the LAN packet path.</li> <li>Schedules rule updates, blocklist processing, monthly history cleanup and configuration backups; rotates the project log.</li> <li>Preserves configuration and processing state through <code>suribk.sh</code>, keeping up to three backup archives.</li> </ul> | <ul> <li>Audita las conexiones del computador con una interfaz IPv4 activa. Toma automáticamente esa interfaz como la LAN inspeccionada, sin WAN.</li> <li>Inspecciona el tráfico en la interfaz LAN seleccionada con una WAN diferente. Selecciona ambas cuando existen varias interfaces IPv4 activas.</li> <li>Utiliza el prefijo IPv4 real de la interfaz seleccionada y excluye las redes LAN/WAN configuradas.</li> <li>Ejecuta Suricata como IDS y utiliza EveBox para consultar y analizar sus alertas. Ambos componentes son obligatorios.</li> <li>El administrador mantiene las selecciones de <code>drop.conf</code> y <code>disable.conf</code>; las actualizaciones programadas las aplican.</li> <li>Genera una lista de destinos IPv4 externos a partir de alertas seleccionadas y la aplica mediante ipset/iptables sobre el tráfico recibido en LAN.</li> <li>Programa actualizaciones de reglas, procesamiento de bloqueos, limpieza mensual del historial y respaldos de configuración; rota el log del proyecto.</li> <li>Respalda configuración y estado de procesamiento mediante <code>suribk.sh</code>, conservando hasta tres archivos de respaldo.</li> </ul> |
| **OUT OF SCOPE** | **FUERA DE ALCANCE** |
| <ul> <li>IPv6 processing, exclusions and blocking are not supported by Suridata; its address handling is IPv4-only.</li> <li>Suricata operates only as an IDS; Suridata does not configure inline packet prevention. Firewall blocking is a separate, asynchronous mechanism.</li> <li>Suridata does not analyze alerts to edit <code>drop.conf</code> or <code>disable.conf</code> automatically. Selecting or adjusting that policy is manual.</li> <li>Auditing local connections does not add OUTPUT rules to block traffic originating on the computer. Existing PREROUTING rules do not provide that coverage.</li> <li>Suridata does not assign interface addresses, configure gateways or set up NAT. The required IPv4 configuration must already exist.</li> <li>The installer configures one inspected LAN interface, not several LAN capture interfaces simultaneously. These are Suridata limits, not limits of the Suricata engine.</li> <li>Suridata does not configure switch traffic mirroring. Traffic not delivered to the selected capture interface is outside its inspection coverage.</li> <li>Configuration backups exclude Suricata event logs and the EveBox event database; they do not preserve the alert history.</li> </ul> | <ul> <li>Suridata no admite procesamiento, exclusiones ni bloqueos IPv6; su manejo de direcciones es exclusivamente IPv4.</li> <li>Suricata opera únicamente como IDS; Suridata no configura prevención de paquetes en línea. El bloqueo del firewall es un mecanismo separado y asíncrono.</li> <li>Suridata no analiza alertas para editar automáticamente <code>drop.conf</code> o <code>disable.conf</code>. La selección y ajuste de esa política son manuales.</li> <li>Auditar conexiones locales no agrega reglas OUTPUT para bloquear tráfico originado en el computador. Las reglas existentes en PREROUTING no proporcionan esa cobertura.</li> <li>Suridata no asigna direcciones a interfaces, configura puertas de enlace ni establece NAT. La configuración IPv4 requerida debe existir previamente.</li> <li>El instalador configura una interfaz LAN de inspección, no varias interfaces LAN de captura simultáneas. Son límites de Suridata, no del motor Suricata.</li> <li>Suridata no configura el mirroring de tráfico en switches. El tráfico que no llega a la interfaz de captura seleccionada queda fuera de su cobertura de inspección.</li> <li>Los respaldos de configuración excluyen los registros de eventos de Suricata y la base de eventos de EveBox; no conservan el historial de alertas.</li> </ul> |

## HOW IT WORKS

---

### Update checks

| Step | Description | Descripción |
|---|---|---|
| Before copying | The installer checks all required source files and destinations, write access, available space, immutable attributes and relevant locks. | El instalador comprueba todos los orígenes y destinos, escritura, espacio disponible, atributos inmutables y bloqueos relevantes. |
| Backup | The installer invokes `suribk.sh`. If `suribk.sh` fails, the installer aborts before pausing consumers or replacing files, without writing `done`. | El instalador invoca `suribk.sh`. Si `suribk.sh` falla, el instalador aborta antes de pausar procesos o reemplazar archivos, sin escribir `done`. |
| Pause | The installer pauses its cron file and stops affected services and daemons. It verifies they have stopped and waits for running jobs before replacing files. If a pause fails before any replacement, the installer attempts to resume the previous consumers and schedule. | El instalador pausa su archivo cron y detiene los servicios y demonios afectados. Comprueba su detención y espera que terminen las tareas en ejecución antes de reemplazar archivos. Si falla una pausa antes de reemplazar archivos, el instalador intenta reanudar los procesos y la programación anteriores. |
| Copy | The installer repeats the checks immediately before copying. It verifies every replacement and its file contents. If a replacement fails, it aborts without `done`; it does not resume the consumers or restore the backup. The paused schedule remains at `/etc/cron.d/suridata.update-disabled`. | El instalador repite las comprobaciones inmediatamente antes de copiar. Comprueba cada reemplazo y el contenido copiado. Si falla un reemplazo, aborta sin `done`; no reanuda los procesos ni restaura el respaldo. La programación pausada permanece en `/etc/cron.d/suridata.update-disabled`. |
| Finish | The installer regenerates its complete cron file and resumes the consumers that were active. It writes `done` only after successful completion. | El instalador regenera su archivo cron completo y reanuda los procesos que estaban activos. Escribe `done` únicamente si termina correctamente. |


### Installation and updates

| Action | Description | Descripción |
|---|---|---|
| Existing dependencies | Reuse installed Suricata and EveBox. The installed project is detected by `/etc/suricata/suridata.sh`, not by its packages or preserved data alone. Before installing packages, ask before changing existing project, Suricata or EveBox configurations and units. No cancels; Enter or Yes saves adjacent `.bak` copies and continues. | Reutiliza Suricata y EveBox instalados. Detecta el proyecto mediante `/etc/suricata/suridata.sh`, no por sus paquetes ni por los datos conservados. Antes de instalar paquetes, pregunta si autoriza cambiar configuraciones y unidades existentes del proyecto, Suricata o EveBox. No cancela; Enter o Sí guarda copias `.bak` junto a los originales y continúa. |
| Install | Validate the LAN IPv4, and the WAN IPv4 when a WAN was selected, before installing packages. Generate `suridata.env`, deploy scripts, configure Suricata for IDS operation, install EveBox, and register cron and log rotation. Require both components and their services; abort on failure without a successful completion message. Run the initial rule update and blocklist refresh. | Valida IPv4 LAN y WAN antes de instalar paquetes. Genera `suridata.env`, despliega scripts y configura Suricata como IDS. Instala EveBox, cron y rotación. Exige ambos componentes y sus servicios; aborta ante fallos sin registrar un cierre exitoso. Ejecuta la actualización inicial de reglas y lista. |
| Update | Require a successful backup. Replace scripts, EveBox configuration/unit, cron, and logrotate settings. Preserve existing `suridata.env`, `drop.conf`, `disable.conf`, `blocksuri.txt`, and `allowsuri.txt`. Create missing data files. | Exige un respaldo correcto. Reemplaza scripts, configuración/unidad EveBox, cron y rotación. Conserva `suridata.env`, `drop.conf`, `disable.conf`, `blocksuri.txt` y `allowsuri.txt` existentes. Crea datos ausentes. |
| Uninstall | Show a warning with everything that will be deleted, ask to proceed and then require typing `YES` in uppercase. Any other answer cancels the whole uninstall. Require a successful backup. Use the repository backup script if the installed one is missing; abort if the backup fails. Wait for processing, rule updates and cleanup to finish before removing project scripts, cron, rotation settings, state, and firewall entries. Ask separately about Suricata packages and EveBox. | Muestra una advertencia con todo lo que se eliminará, pide confirmar y luego exige escribir `YES` en mayúsculas. Cualquier otra respuesta cancela toda la desinstalación. Exige un respaldo correcto. Usa el script de respaldo del repositorio si falta el instalado; aborta si el respaldo falla. Espera a que terminen el procesamiento, la actualización de reglas y la limpieza antes de eliminar scripts, cron, rotación, estado y reglas. Pregunta por separado por los paquetes de Suricata y EveBox. |

### Configuration

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Suridata requires only LAN. With one UP interface with global IPv4, it selects LAN automatically and omits WAN. With several candidates, it asks WAN first only to protect its IPv4 networks from blocking, then LAN among the remaining candidates. It asks LAN even if only one candidate remains. Installation aborts with <code>ERROR: ... -abort</code> if the selected LAN has no configured IPv4 address. Select an address when several exist. The network and mask come from that address and its actual prefix. These installers do not configure network interfaces. Interface/address values supplied by a parent installer are validated and reused without asking for them again. A missing interface selection is collected interactively.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Suridata solo exige LAN. Con una interfaz UP con IPv4 global, selecciona LAN automáticamente y omite WAN. Con varias candidatas, pregunta WAN primero únicamente para proteger sus redes IPv4 de los bloqueos y después LAN entre las restantes. Pregunta LAN aunque solo quede una candidata. La instalación aborta con <code>ERROR: ... -abort</code> si LAN no tiene IPv4 configurada. Selecciona una dirección cuando existan varias. La red y máscara proceden de esa dirección y su prefijo real. Estos instaladores no configuran interfaces. Los valores de interfaz/dirección enviados por otro instalador se validan y reutilizan sin preguntarlos de nuevo. Una selección de interfaz no proporcionada se solicita de forma interactiva.
    </td>
  </tr>
</table>

#### suridata.env

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">Edit <code>/etc/suricata/data/suridata.env</code> using plain <code>KEY=value</code> lines, without surrounding quotes or spaces.</td>
    <td style="width: 50%; vertical-align: top;">Edita <code>/etc/suricata/data/suridata.env</code> con líneas <code>KEY=value</code>, sin comillas ni espacios externos.</td>
  </tr>
</table>

| Key | Description | Descripción |
|---|---|---|
| `WAN_IFACE` | Optional. WAN interface whose configured IPv4 networks are excluded. Absent with one eligible interface, since there is no WAN to exclude. | Opcional. Interfaz WAN cuyas redes IPv4 configuradas se excluyen. Ausente cuando existe una sola interfaz válida, porque no hay WAN que excluir. |
| `INTERFACESv4` | Inspected interface. Always the LAN suridata watches. | Interfaz inspeccionada. Siempre la LAN que suridata vigila. |
| `SERV_SUBNET` | LAN IPv4 network address derived from the selected interface address. | Dirección de red IPv4 LAN calculada desde la dirección seleccionada. |
| `SERV_MASK` | Actual LAN netmask; used together with `SERV_SUBNET` for exclusions. | Máscara real LAN; utilizada junto con `SERV_SUBNET` para las exclusiones. |
| `BACKUP_DIR` | Backup directory. It must be `/etc/bak/suridata`, exclusive to `suribk.sh`; any other value aborts the backup. | Directorio de respaldos. Debe ser `/etc/bak/suridata`, exclusivo de `suribk.sh`; cualquier otro valor aborta el respaldo. |

#### Lists and rules

`suridata.sh` reads the `.txt` lists in `/etc/suricata/acl` every five minutes. `ipset` only receives the resulting IPs from `blocksuri.txt`, and `iptables` blocks them.

`suridata.sh` lee cada cinco minutos las listas `.txt` de `/etc/suricata/acl`. `ipset` solo recibe las IP resultantes de `blocksuri.txt`, e `iptables` las bloquea.

| File | Description | Descripción |
|---|---|---|
| `blocksuri.txt` | Blocked IPs. `suridata.sh` fills it from the alerts; the administrator can remove or add IPs. | IP bloqueadas. `suridata.sh` la llena a partir de las alertas; el administrador puede quitar o agregar IP. |
| `allowsuri.txt` | IPs that are never blocked. Only the administrator edits it. | IP que nunca se bloquean. Solo la edita el administrador. |
| `dns.txt` | Optional. Public DNS servers that are never blocked. The administrator decides whether to download it. | Opcional. Servidores DNS públicos que nunca se bloquean. El administrador decide si la descarga. |
| `drop.conf` | Rules whose alerts block an IP. The administrator edits it and `suricataupdate.sh` applies it. | Reglas cuyas alertas bloquean una IP. La edita el administrador y la aplica `suricataupdate.sh`. |
| `disable.conf` | Rules that are turned off and raise no alerts. The administrator edits it and `suricataupdate.sh` applies it. | Reglas desactivadas, que no generan alertas. La edita el administrador y la aplica `suricataupdate.sh`. |

#### False positives and exclusions

Suridata can block legitimate IPs and DNS servers (false positives). By default it only excludes four things: the LAN, the WAN, `0.0.0.0` and loopback. It also skips DNS alerts, because their external IP is usually the DNS server; `ET DROP` and `ET TOR` signatures still block. This does not cover every case, for example DNS traffic that Suricata does not recognize as DNS. The rest is up to the administrator:

Suridata puede bloquear IP y servidores DNS legítimos (falsos positivos). Por defecto solo excluye cuatro cosas: la LAN, la WAN, `0.0.0.0` y loopback. También omite las alertas DNS, porque su IP externa suele ser el servidor DNS; las firmas `ET DROP` y `ET TOR` sí bloquean. Esto no cubre todos los casos, por ejemplo el tráfico DNS que Suricata no reconoce como DNS. El resto lo decide el administrador:

| To avoid blocking | Description | Descripción |
|---|---|---|
| Public DNS servers | Download `dns.txt` to `/etc/suricata/acl`. If `suridata.sh` finds it there, it excludes its IPs on the next run. To stop using it, delete the file. | Descarga `dns.txt` en `/etc/suricata/acl`. Si `suridata.sh` la encuentra ahí, excluye sus IP en la siguiente ejecución. Para dejar de usarla, borra el archivo. |
| Public DNS servers, without a list | Use a local DNS server, such as Unbound, on this server and point the clients to it. Its own queries are not affected by the Suridata rules. | Usa un DNS local, como Unbound, en este servidor y dirige a él los clientes. Las reglas de Suridata no afectan a sus propias consultas. |
| Any other IP | Add it to `/etc/suricata/acl/allowsuri.txt`, one IPv4 per line. | Agrégala en `/etc/suricata/acl/allowsuri.txt`, una IPv4 por línea. |

```bash
sudo wget -qO /etc/suricata/acl/dns.txt https://raw.githubusercontent.com/maravento/vault/master/acl/dns.txt
sudo chmod 600 /etc/suricata/acl/dns.txt
```

> **⚠️ WARNING -- DNS allow list:** Suridata will not block any DNS server in this list, even when an alert points to it. A client that sets one of them manually can use it unless the firewall blocks it. If you only need a few, add them to `allowsuri.txt` instead.
>
> **⚠️ WARNING -- Lista de DNS permitidos:** Suridata no bloqueará ningún DNS de esta lista, aunque una alerta lo señale. Un cliente que configure uno manualmente podrá usarlo, salvo que el cortafuegos lo bloquee. Si solo necesitas algunos, agrégalos en `allowsuri.txt`.

### Alert processing and blocking

| Stage | Description | Descripción |
|---|---|---|
| Rule selection | `disable.conf` suppresses selected rules. `drop.conf` converts selected signatures to the drop action through `suricata-update`. Both accept SID and `re:` selections. | `disable.conf` desactiva reglas seleccionadas. `drop.conf` convierte firmas a drop mediante `suricata-update`. Ambos aceptan SID y selecciones `re:`. |
| Detection | Suricata operates as an IDS using AF-PACKET. Drop-action signatures select alerts for subsequent blocklist processing; they do not make AF-PACKET an inline IPS. | Suricata funciona como IDS mediante AF-PACKET. Las firmas drop seleccionan alertas para procesar bloqueos posteriores. No convierten AF-PACKET en IPS en línea. |
| Event reading | Read `/var/log/suricata/eve.json` from the saved byte offset and track its device/inode identity. Start from zero when a recorded identity changes after rotation. Rescan existing events for newly selected drop SIDs. Requires one JSON event per line:<ul><li>Process only lines that end on a newline.</li><li>Keep the final fragment without a newline pending for the next run.</li><li>Skip damaged lines, count them and report them with a `WARNING`.</li><li>Save the position after the last processed line.</li><li>Keep the position unchanged when the read fails.</li></ul> | Lee `/var/log/suricata/eve.json` desde el desplazamiento guardado y registra su identidad mediante dispositivo e inode. Empieza desde cero cuando cambia una identidad registrada después de rotar el archivo. Revisa eventos anteriores para nuevos SID drop. Exige un evento JSON por línea:<ul><li>Procesa únicamente las líneas terminadas en salto de línea.</li><li>Conserva pendiente el fragmento final sin salto de línea.</li><li>Descarta las líneas dañadas, las cuenta y las informa con `WARNING`.</li><li>Guarda la posición después de la última línea procesada.</li><li>Conserva la posición cuando falla la lectura.</li></ul> |
| Address selection | Select the external endpoint when the other endpoint matches an excluded LAN/WAN prefix. Ignore flows with both endpoints local or both external. DNS alerts do not add IPs, except `ET DROP` and `ET TOR` signatures; they still appear in EveBox. Accept IPv4 only. | Selecciona el extremo externo cuando el otro coincide con un prefijo LAN/WAN excluido. Ignora flujos completamente locales o externos. Las alertas DNS no agregan IP, salvo las firmas `ET DROP` y `ET TOR`; siguen apareciendo en EveBox. Acepta solamente IPv4. |
| Exclusions | Exclude the LAN network using `SERV_SUBNET`/`SERV_MASK` and, when `WAN_IFACE` exists, its current IPv4 networks. `0.0.0.0`, which ipset rejects, and loopback (`127.0.0.0/8`) are always ignored. Remove matching addresses already listed. If a configured WAN has no IPv4, abort before changing the blocklist or ipset. Existing blocks remain unchanged. | Excluye la red LAN mediante `SERV_SUBNET`/`SERV_MASK` y, cuando existe `WAN_IFACE`, sus redes IPv4 actuales. `0.0.0.0`, que ipset rechaza, y loopback (`127.0.0.0/8`) siempre se ignoran. Retira direcciones coincidentes previamente listadas. Si una WAN configurada carece de IPv4, aborta antes de modificar la lista o el ipset. Conserva los bloqueos existentes. |
| DNS allow list | `/etc/suricata/acl/dns.txt` is optional and is not installed. If it exists, its IPs are never blocked, whatever the signature, and they are removed from `blocksuri.txt` and from the ipset. If it does not exist, it is ignored. | `/etc/suricata/acl/dns.txt` es opcional y no se instala. Si existe, sus IP nunca se bloquean, sea cual sea la firma, y se retiran de `blocksuri.txt` y del ipset. Si no existe, se ignora. |
| Administrator allow list | `/etc/suricata/acl/allowsuri.txt` is installed with no addresses. Add the IPs that Suridata must never block, one IPv4 per line; ranges are ignored. The next run removes them from `blocksuri.txt` and from the ipset. A listed IP is not blocked even if it is malicious; its alerts still appear in EveBox. | `/etc/suricata/acl/allowsuri.txt` se instala sin direcciones. Agrega las IP que Suridata nunca debe bloquear, una IPv4 por línea; los rangos se ignoran. La siguiente ejecución las retira de `blocksuri.txt` y del ipset. Una IP incluida no se bloquea aunque sea maliciosa; sus alertas siguen apareciendo en EveBox. |
| Persistent list | Append unique addresses to `/etc/suricata/acl/blocksuri.txt`. There is no automatic expiration. Manual removal applies on the next refresh, but matching alerts may add addresses again. | Agrega direcciones únicas a `/etc/suricata/acl/blocksuri.txt`. No existe vencimiento automático. La eliminación manual aplica al actualizar. Alertas coincidentes pueden agregar direcciones nuevamente. |
| Firewall | Populate a temporary ipset and swap it into `suridata`. Add destination `NFLOG` and `DROP` rules in `mangle/PREROUTING` on the LAN interface. Refresh existing blocks even without new matching SIDs. | Carga un ipset temporal e intercámbialo con `suridata`. Agrega reglas de destino `NFLOG` y `DROP` en `mangle/PREROUTING` sobre LAN. Actualiza bloqueos aunque no existan nuevos SID. |
| Personal use | A single interface supports IDS inspection and EveBox analysis of the computer's connections. Existing PREROUTING destination rules do not block locally generated outbound traffic; this mode does not add OUTPUT rules. | Una sola interfaz permite inspección IDS y análisis en EveBox de las conexiones del computador. Las reglas de destino existentes en PREROUTING no bloquean el tráfico saliente generado localmente; este modo no agrega reglas OUTPUT. |

> **⚠️ WARNING -- Blocking policy:** Review the supplied SID and category selections before deployment. False positives can block legitimate IPs and DNS servers; see `False positives and exclusions`.
>
> **⚠️ WARNING -- Política de bloqueo:** Revisa los SID y categorías antes del despliegue. Los falsos positivos pueden bloquear IP y DNS legítimos; consulta `False positives and exclusions`.

### EveBox

[<img src="img/evebox.png" width="100%" alt="EveBox dashboard">](https://www.maravento.com)

| Setting | Description | Descripción |
|---|---|---|
| Access | Open `http://localhost:5636` on the server. Listen on `127.0.0.1`, without TLS or authentication. | Abre `http://localhost:5636` en el servidor. Escucha en `127.0.0.1`, sin TLS ni autenticación. |
| Storage | SQLite event storage with seven-day configured retention. Read `eve.json` and `eve.*.json`. | Almacena eventos en SQLite con retención configurada de siete días. Lee `eve.json` y `eve.*.json`. |
| Service | Run as root under systemd with automatic restart. | Ejecuta como root mediante systemd con reinicio automático. |

### Scheduled tasks and logs

| Schedule / path | Description | Descripción |
|---|---|---|
| `/etc/cron.d/suridata` | Single project schedule file, owned by root with mode `644`. | Archivo único de tareas, propiedad root con permisos `644`. |
| Every five minutes | Run `suridata.sh`. | Ejecuta `suridata.sh`. |
| Daily at 02:00 | Run `suricataupdate.sh`: stop and verify both services, update rules, then start both services. If the update fails, start both services again and abort. | Ejecuta `suricataupdate.sh`: detiene y verifica ambos servicios, actualiza reglas e inicia ambos servicios. Si la actualización falla, vuelve a iniciar ambos servicios y aborta. |
| Monthly | Run `suricataclean.sh` and `suribk.sh` as separate tasks. | Ejecuta `suricataclean.sh` y `suribk.sh` como tareas separadas. |
| `surisetup.log` | Installer log beside `surisetup.sh`; emptied on each invocation. | Registro junto a `surisetup.sh`; vaciado en cada ejecución. |
| `/var/log/suridata.log` | Shared operational log; weekly rotation, seven retained rotations. | Registro operativo compartido; rotación semanal, siete archivos retenidos. |
| `/etc/logrotate.d/suridata` | Rotation settings for the operational log, owned by root with mode `644`. | Configuración de rotación del registro operativo, propiedad root con permisos `644`. |
| `/var/lib/suricata/suridata.offset` | Saved byte position and device/inode identity of `eve.json`. | Posición en bytes e identidad mediante dispositivo e inode de `eve.json`. |
| `/var/lib/suricata/suridata.sids` | Previously processed drop SID selection. | Selección de SID drop procesados anteriormente. |

### Backups and cleanup

| Operation | Description | Descripción |
|---|---|---|
| Backup | Create `suribk_YYYYMMDD_HHMMSS.zip` in `BACKUP_DIR`. Keep at most three archives. Store existing Suricata/EveBox settings, project cron and rotation settings, EveBox unit/repository list, offset, and SID state. Exclude downloaded rules under `/var/lib/suricata` and event history. | Crea `suribk_YYYYMMDD_HHMMSS.zip` en `BACKUP_DIR`. Conserva hasta tres archivos. Incluye configuración Suricata/EveBox, cron, rotación, unidad/repositorio EveBox, desplazamiento y estado SID. Excluye reglas descargadas e historial. |
| Backup directory | Use a dedicated directory. After creating an archive, the backup script removes entries that are not its own backups. | Utiliza un directorio exclusivo. Después de crear el respaldo, el script elimina las entradas que no sean copias suyas. |
| Cleanup | Monthly cleanup limits the accumulation of logs and events. Disk usage depends on traffic and configuration. Networks with higher activity may exceed 100 GB per month. Acquire the maintenance and Suridata locks. Stop and verify Suricata and EveBox before clearing logs, compressed logs, and saved offset. Remove EveBox event databases and bookmarks. Keep EveBox configuration database and the persistent blocklist. Start both services after all cleanup. | La limpieza mensual limita la acumulación de registros y eventos. El espacio utilizado depende del tráfico y la configuración. En redes con mayor actividad, puede superar 100 GB mensuales. Adquiere los bloqueos de mantenimiento y Suridata. Detiene y verifica Suricata y EveBox antes de borrar registros, comprimidos y desplazamiento. Elimina bases de eventos y marcadores EveBox. Conserva configuración EveBox y lista persistente. Inicia ambos servicios después de completar la limpieza. |

#### Restore

| Description | Descripción |
|---|---|
| **Steps**. `--restore` lists the backups by date and asks you to choose one; Enter cancels. It shows what it replaces and asks you to type `RESTORE`. It then makes a new backup and stops if that fails. Suridata must be installed. It works even if `suridata.env` is missing or damaged. | **Pasos**. `--restore` lista las copias por fecha y pide elegir una; Enter cancela. Muestra lo que reemplaza y pide escribir `RESTORE`. Después hace una copia nueva y se detiene si esta falla. Suridata debe estar instalado. Funciona aunque `suridata.env` falte o esté dañado. |
| **Restored**. `/etc/suricata`, `/etc/evebox`, `evebox.service`, and the project `logrotate` and cron files. Restored `drop.conf` and `disable.conf` apply at the next rule update. | **Se restaura**. `/etc/suricata`, `/etc/evebox`, `evebox.service`, y los archivos de `logrotate` y cron del proyecto. `drop.conf` y `disable.conf` restaurados se aplican en la siguiente actualización de reglas. |
| **Kept**. The current list of blocked IPs, `blocksuri.txt`. It is recovered from the backup only if it is missing. Files that exist now and are not in the backup are also kept. | **Se conserva**. La lista actual de IP bloqueadas, `blocksuri.txt`. Solo se recupera de la copia si falta. También se conservan los archivos que existen hoy y no están en la copia. |
| **Not restored**. `suribk.sh`, `evebox.list`, `suridata.offset` and `suridata.sids`. The backup does not include rules or events. | **No se restaura**. `suribk.sh`, `evebox.list`, `suridata.offset` y `suridata.sids`. La copia no incluye reglas ni eventos. |
| **Refused**. A damaged backup, one with unexpected files, one whose `suridata.env` is invalid or has another `BACKUP_DIR`, one whose network or interfaces do not exist on this server, or one where a folder is a link on only one side. | **Se rechaza**. Una copia dañada, una con archivos inesperados, una cuyo `suridata.env` es inválido o tiene otro `BACKUP_DIR`, una cuya red o interfaces no existen en este servidor, o una donde una carpeta es un enlace en un solo lado. |
| **Interruption**. Suricata and EveBox restart. `--restore` waits up to 60 seconds for each project lock. If the restore fails, the message says what to do: repeat it, or choose a known good backup. After a failed restore the chosen backup is kept, so there can be more than three until the next backup or restore that ends well. | **Interrupción**. Suricata y EveBox se reinician. `--restore` espera hasta 60 segundos por cada bloqueo del proyecto. Si la restauración falla, el mensaje indica qué hacer: repetirla o elegir una copia que haya funcionado. Tras una restauración fallida se conserva la copia elegida; puede haber más de tres hasta el siguiente respaldo o restauración que termine bien. |
| **After a failed update**. A failed `surisetup.sh --update` leaves the project cron file paused and both services stopped. `--restore` activates the cron file again and starts the services. Choose a backup made before the failure: one made during the pause does not include the cron file. `--restore` does not run while `surisetup.sh` is running. | **Después de una actualización fallida**. Un `surisetup.sh --update` fallido deja en pausa el archivo cron del proyecto y detenidos ambos servicios. `--restore` activa de nuevo el archivo cron e inicia los servicios. Elija una copia anterior al fallo: una hecha durante la pausa no incluye el archivo cron. `--restore` no se ejecuta mientras `surisetup.sh` esté en marcha. |

## ⚠️ WARNING: NETWORK ACCESS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This project is designed for use on a local network (LAN). It does not include the security hardening needed for direct exposure to the internet. If internet access is required, an on-demand tunnel is recommended instead of opening ports directly. This enables access when needed without leaving the server permanently exposed.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Este proyecto está diseñado para usarse en una red local (LAN). No cuenta con las medidas de seguridad necesarias para exponerlo directamente a Internet. Si se requiere acceso desde Internet, se recomienda utilizar un túnel bajo demanda en lugar de abrir puertos directamente. Así, el acceso se habilita cuando hace falta y el servidor no queda expuesto permanentemente.
    </td>
  </tr>
</table>

**Optional tunnel:**
- [Cloudflare Tunnel with Zero Trust Recommended](https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/cftunnel.sh)

## NOTICE

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>This repository</strong>
      <ul>
        <li>May include third-party components.</li>
        <li>Does not accept Pull Requests. Changes must be proposed via Issues.</li>
        <li>This project does not support backward compatibility. New versions may require configuration changes or reinstallation.</li>
        <li>Adding custom tasks to the project's cron file is not recommended because each installation or update rewrites it.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Este repositorio</strong>
      <ul>
        <li>Puede incluir componentes de terceros.</li>
        <li>No acepta Pull Requests. Los cambios deben proponerse mediante Issues.</li>
        <li>Este proyecto no soporta retrocompatibilidad. Las nuevas versiones pueden requerir cambios de configuración o una reinstalación.</li>
        <li>No se recomienda programar tareas propias en el cron del proyecto, ya que se reescribe en cada instalación o actualización.</li>
      </ul>
    </td>
  </tr>
</table>

## DISCLAIMER

---

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
