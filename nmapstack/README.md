<!--
NmapStack documentation
FILE: nmapstack/README.md
-->

# [NmapStack](https://github.com/maravento)

[![status-beta](https://img.shields.io/badge/status-beta-magenta.svg)](https://github.com/maravento/vault)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
    NmapStack is a network scanning and auditing toolkit built around Nmap. It discovers, analyzes, and monitors network devices, services, and ports. Its results help assess a network's status and exposure through on-demand audits or continuous monitoring. No agents or software need to be installed on audited devices.
    </td>
    <td style="width: 50%; vertical-align: top;">
    NmapStack es un conjunto de herramientas de escaneo y auditoría de redes basadas en Nmap. Permite descubrir, analizar y supervisar dispositivos, servicios y puertos. Sus resultados ayudan a evaluar el estado y la exposición de una red mediante auditorías puntuales o supervisión continua. No requiere instalar agentes ni software en los equipos auditados.
    </td>
  </tr>
</table>

<!-- markdownlint-disable MD033 -->

## REQUIREMENTS

---

### Network

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Nwatch installation and update require the following:</p>
      <ul>
        <li>At least one interface must have an UP link and configured global IPv4.</li>
        <li>Internet access is required when installing or updating packages and downloading components.</li>
      </ul>
      <p>The operation continues if the applicable requirements above are met; otherwise, it aborts.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>La instalación y actualización de Nwatch requieren lo siguiente:</p>
      <ul>
        <li>Al menos una interfaz debe tener enlace UP e IPv4 global configurada.</li>
        <li>Se requiere Internet para instalar o actualizar paquetes y descargar componentes.</li>
      </ul>
      <p>La operación continúa si se cumplen los requisitos anteriores que correspondan; de lo contrario, aborta.</p>
    </td>
  </tr>
</table>


## REPOSITORY STRUCTURE

---

```
nmapstack/
├── linux/                          # on-demand Linux scan and report
│   └── nreport.sh                  # local scan and HTML report
│
├── nwatch/                         # web dashboard
│   ├── nwatchsetup.sh              # installer, updater and uninstaller
│   ├── tools/                      # deployed to: /var/www/nwatch/tools [0755 root:root]
│   │   ├── nwatchbk.sh             # configuration and SQLite backup [0750 root:root]
│   │   ├── nwatchenv.sh            # shared Bash configuration reader [0644 root:root]
│   │   ├── nwatchlan.sh            # LAN discovery daemon [0750 root:root]
│   │   └── nwatchports.sh          # port audit daemon and mode CLI [0750 root:root]
│   └── web/                        # deployed to: /var/www/nwatch/web [0755 www-data:www-data]
│       ├── index.php               # dashboard entry point [0644 www-data:www-data]
│       ├── lan.html                # LAN devices view [0644 www-data:www-data]
│       ├── nwatch.conf             # deployed to: /etc/apache2/sites-available/nwatch.conf [0644 root:root]
│       ├── nwatchapi.php           # JSON API [0644 www-data:www-data]
│       └── ports.html              # port audit view [0644 www-data:www-data]
│
└── win/                            # Windows package metadata
    ├── changelog.txt               # version history
    └── nscan.exe.sha256            # Nscan checksum
```

### Additional Installed Paths

```text
etc/
├── apache2/
│   └── sites-enabled/
│       └── nwatch.conf             # link to ../sites-available/nwatch.conf [0777 root:root]
├── bak/
│   └── nwatch/                     # configuration backups [0700 root:root]
├── cron.d/
│   ├── nwatch                      # scheduled tasks [0644 root:root]
│   └── nwatch.lock                 # cron writer lock [0600 root:root]
├── logrotate.d/
│   └── nwatch                      # log rotation policy [0644 root:root]
└── nwatch/                         # configuration directory [0750 root:www-data]
    └── nwatch.env                  # generated configuration [0640 root:www-data]

var/
├── log/
│   └── nwatch.log                  # shared daemon log [0640 root:root]
└── www/
    └── nwatch/                     # panel root [0755 root:root]
        └── data/                   # runtime state [0775 www-data:www-data]
            ├── nwatch.db           # SQLite database [0640 root:www-data]
            ├── port_scan_status.conf # last port scan status [0664 www-data:www-data]
            └── ports_mode.conf     # active mode and target IP [0664 www-data:www-data]
```

## WINDOWS

---

### REQUIREMENTS

- [nmap](https://nmap.org/download#windows)
- [npcap](https://nmap.org/download#windows)
- [libxslt (xsltproc)](https://www.zlatkovic.com/pub/libxml/)
- [Microsoft Visual C++ Runtimes](https://gitlab.com/stdout12/vcredist/-/releases)

### DATA SHEET

| File |  OS  | Size |
| :--: | :--: | :--: |
| [nscan.exe (.zip)](https://mega.nz/file/3M0jiCJZ#mjpJLQyi1kKmx7M9R6FiUBGV9Z9NajebQIcYCc7tk08) | Windows 10/11 x64 | 44.4 MB |

### HOW TO USE

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Temporarily disable your antivirus, antimalware, SmartScreen, or other operating system security software. Close all windows and make sure your PC's date and time are correct. Unzip <code>nscan.exe (.zip)</code> to your desktop. Double-click the file, allow it to run with elevated privileges, and follow the on-screen instructions.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Desactive temporalmente el antivirus, antimalware, SmartScreen o cualquier otra solución de seguridad del sistema operativo. Cierre todas las ventanas y verifique que la fecha y la hora de su PC sean correctas. Descomprima <code>nscan.exe (.zip)</code> en el escritorio. Haga doble clic en el archivo, acepte la ejecución con privilegios y siga las instrucciones en pantalla.
    </td>
  </tr>
</table>

> This is recommended because the project packages batch scripts in an .exe, which antivirus software may flag as a false positive. If you have concerns, unzip the .exe and review the scripts, run the packages manually, or choose not to use the project.
>
> Se recomienda hacerlo porque el proyecto empaqueta scripts batch en un .exe, que los antivirus podrían marcar por error. Si tiene dudas, puede descomprimir el .exe y revisar los scripts, ejecutar los paquetes manualmente o no usar este proyecto.

### HOW IT WORKS

> **⚠️ WARNING -- Existing Nmap and Npcap installations:** **Before continuing:** If Nmap or Npcap is already installed on your PC, uninstall it before using this tool to avoid version conflicts.
>
> **⚠️ WARNING -- Existing Nmap and Npcap installations:** **Antes de continuar:** Si Nmap o Npcap ya está instalado en su PC, desinstálelo antes de usar esta herramienta para evitar conflictos de versiones.

#### Start

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     When the program starts, it asks you to connect to your data network. Press OK to continue or Cancel to abort.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Al iniciar, el programa le pedirá que se conecte a la red de datos. Presione OK para continuar o Cancel para abortar.
    </td>
  </tr>
</table>

[![Image](img/nscan-welcome.png)](https://www.maravento.com)

#### Scan Selector

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Select the scan mode. Press OK to continue or Cancel to abort.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Seleccione el modo de escaneo. Presione OK para continuar o Cancel para abortar.
    </td>
  </tr>
</table>

[![Image](img/nscan-selector.png)](https://www.maravento.com)

#### Scanning Modes

| Scan Mode | Nmap Options | Description | Descripción |
| --------- | ------------ | ----------- | ----------- |
| 1. LAN Scan | `-sS -T4 -F -sV` | Fast network scan with service detection | Escaneo rápido de red con detección de servicios |
| 2. Advanced LAN Scan | `-sS -T4 -p- -sV -sC --max-retries 3 --host-timeout 5m` | In-depth scan of all ports with scripts | Escaneo detallado de todos los puertos con scripts |
| 3. IP Scan | `-Pn -sS -T4 -p- -sV --version-intensity 8 -sC -O --script vuln --traceroute -oA scan_ip --max-retries 3 --host-timeout 10m` | Comprehensive audit of one host, including OS detection, vulnerability scanning, and detailed service enumeration | Auditoría completa de un host con detección del sistema operativo, búsqueda de vulnerabilidades y enumeración detallada de servicios |

#### Installation Messages

| Message | Description | Descripción |
| --- | --- | --- |
| <img src="img/nscan-extract.png" width="250" alt="Image"> | Extracting Nscan files during setup. | Extrayendo los archivos de Nscan durante la instalación. |
| <img src="img/nscan-visual.png" width="250" alt="Image"> | Installing the Microsoft Visual C++ runtimes. | Instalando los runtimes de Microsoft Visual C++. |

#### Scan Messages

| Message | Description | Descripción |
| --- | --- | --- |
| <img src="img/nscan-ipscan.png" width="250" alt="Image"> | Option 3: Scan a single IPv4 address. IP ranges are not accepted. | Opción 3: Escanea una dirección IPv4 específica. No se aceptan rangos. |
| <img src="img/nscan-invalidip.png" width="250" alt="Image"> | The entered IPv4 address is invalid. | La dirección IPv4 ingresada no es válida. |
| <img src="img/nscan-scanning.png" width="250" alt="Image"> | Scanning the IP address or network. | Escaneando la dirección IP o la red. |
| <img src="img/nscan-advanced.png" width="250" alt="Image"> | Running an intensive scan. | Ejecutando un escaneo intensivo. |
| <img src="img/nscan-end.png" width="250" alt="Image"> | The scan completed successfully. | El escaneo finalizó correctamente. |

#### Error Messages

| Message | Description | Descripción |
| --- | --- | --- |
| <img src="img/nscan-cancel.png" width="250" alt="Image"> | You clicked "Cancel" or an error occurred during installation. | Hizo clic en "Cancelar" o ocurrió un error durante la instalación. |
| <img src="img/nscan-errordependencies.png" width="250" alt="Image"> | A dependency could not be installed. | No se pudo instalar una dependencia. |
| <img src="img/nscan-nointernet.png" width="250" alt="Image"> | No internet connectivity detected. | No se detectó conectividad a internet. |
| <img src="img/nscan-osincompatible.png" width="250" alt="Image"> | The installer is running on an incompatible operating system. | El instalador se está ejecutando en un sistema operativo incompatible. |

#### Npcap

![Image](img/nscan-npcap.png)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Nscan requires Npcap, which is available in a free version. The installer does not install it automatically because the free version is not an OEM version and does not support silent installation with the <code>/S</code> option. When prompted, complete the Npcap installation manually. The free version can be used on up to 5 machines. For details, see <a href="https://npcap.com/oem/">Npcap OEM</a>.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Nscan requiere Npcap, disponible en una versión gratuita. El instalador no lo instala automáticamente porque esa versión no es OEM y no admite instalaciones silenciosas con la opción <code>/S</code>. Cuando el instalador se lo solicite, complete la instalación de Npcap manualmente. La versión gratuita puede usarse en hasta 5 equipos. Para más información, consulte <a href="https://npcap.com/oem/">Npcap OEM</a>.
    </td>
  </tr>
</table>

#### Report

![Image](img/nscan-report.png)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Nscan saves scan reports in the <code>Desktop\Report</code> folder, according to the scan type. Each report includes a timestamp with the date and time of the scan.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Nscan guarda los informes de escaneo en la carpeta <code>Desktop\Report</code>, según el tipo de escaneo. Cada archivo incluye la fecha y la hora en que se ejecutó el escaneo.
    </td>
  </tr>
</table>

#### Telemetry

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Nscan sends the developer information only to confirm that installation completed successfully. The information is used for statistics and to improve the installer. It includes the computer name, the Windows user name, the date and time, and the installation status. Example:
    </td>
    <td style="width: 50%; vertical-align: top;">
     Nscan solo envía información al desarrollador para confirmar que la instalación finalizó correctamente. Esta información sirve para elaborar estadísticas y mejorar el instalador. Incluye el nombre del equipo, el usuario de Windows, la fecha y la hora, y el estado de la instalación. Ejemplo:
    </td>
  </tr>
</table>

```bash
Package Installation
Hostname=DESKTOP-XXXXXXX
User=User
Date=mié. 13/11/2024 Time= 6:44:17,39
Status=Installed
Package: Nscan
```

#### Packages and Tools

- [7zSFX Builder](https://sourceforge.net/projects/s-zipsfxbuilder/)
- [curl for Windows](https://curl.se/windows/)
- [libxslt (xsltproc)](https://www.zlatkovic.com/pub/libxml/)
- [nmap](https://nmap.org/download#windows)
- [npcap](https://nmap.org/download#windows)
- [Quick Batch File Compiler](https://www.abyssmedia.com/quickbfc/)
- [RapidCRC Unicode](https://www.ov2.eu/programs/rapidcrc-unicode)
- [vcredist](https://gitlab.com/stdout12/vcredist/-/releases)
- [WinZenity](https://github.com/maravento/vault/tree/master/winzenity)

## LINUX

---

### REQUIREMENTS

#### Compatibility

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Only tested on Ubuntu 24.04/26.04 LTS. Other versions or distributions are not tested and are used at your own risk.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Solo probado en Ubuntu 24.04/26.04 LTS. Otras versiones o distribuciones no están probadas y se usan bajo tu responsabilidad.
    </td>
  </tr>
</table>

#### Software

- nmap, xsltproc, iproute2, util-linux, grep, sed, coreutils

```bash
apt-get install -y nmap xsltproc iproute2 util-linux grep sed coreutils
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>nreport.sh</code> checks these dependencies at startup and installs the missing ones. It needs an interface with IPv4 and internet access to do so.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>nreport.sh</code> verifica estas dependencias al iniciar e instala las que falten. Para hacerlo necesita una interfaz con IPv4 y acceso a internet.
    </td>
  </tr>
</table>

### HOW TO USE

```bash
wget -q https://raw.githubusercontent.com/maravento/vault/master/nmapstack/linux/nreport.sh -O nreport.sh
sudo bash nreport.sh
```

### HOW IT WORKS

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Nreport can run on Linux with the same scan modes:</strong><br><br> 1. <code>LAN Scan</code><br> 2. <code>Advanced LAN Scan</code><br> 3. <code>IP/Host Scan</code> <br><br> Nreport saves reports in <code>/home/&lt;local_user&gt;/Report</code>. It selects the non-root account with the lowest eligible UID, an interactive shell and membership in <code>sudo</code>.<br> Each report includes a timestamp with the date and time of the scan. <br><br> Intermediate <code>.xml</code>/<code>.nmap</code>/<code>.gnmap</code> files are deleted after each scan; only the final HTML report is kept. The report is never opened automatically in a browser. <br><br> On Linux, options 2 and 3 use <code>--host-timeout 30m</code>. The limit applies to each host, not to the whole LAN scan. A <code>WARNING</code> shows it before the scan starts. If a host exceeds it, the report marks it as <code>INCOMPLETE: time limit reached</code> and the summary shows <code>Incomplete Hosts</code>. The ports of that host are unknown, not closed.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Nreport puede ejecutarse en Linux con los mismos modos de escaneo:</strong><br><br> 1. <code>LAN Scan</code><br> 2. <code>Advanced LAN Scan</code><br> 3. <code>IP/Host Scan</code> <br><br> Nreport guarda los informes en <code>/home/&lt;local_user&gt;/Report</code>. Selecciona la cuenta sin privilegios con el menor UID elegible, shell interactivo y pertenencia a <code>sudo</code>.<br> Cada informe incluye la fecha y la hora en que se ejecutó el escaneo. <br><br> Los archivos intermedios <code>.xml</code>/<code>.nmap</code>/<code>.gnmap</code> se eliminan al terminar cada escaneo; solo queda el informe HTML final. El informe nunca se abre automáticamente en un navegador. <br><br> En Linux, las opciones 2 y 3 usan <code>--host-timeout 30m</code>. El límite se aplica a cada equipo, no al escaneo completo de la LAN. Un <code>WARNING</code> lo muestra antes de empezar el escaneo. Si un equipo lo supera, el informe lo marca con <code>INCOMPLETE: time limit reached</code> y el resumen muestra <code>Incomplete Hosts</code>. Los puertos de ese equipo se desconocen; no están cerrados.
    </td>
  </tr>
</table>

#### HTML report conversion

| Step | Description | Descripción |
| --- | --- | --- |
| 1 | The project's own stylesheet, written to the temporary directory. A failure logs `INFO: ... -retry` and step 2 runs | La hoja de estilo propia del proyecto, escrita en el directorio temporal. Un fallo registra `INFO: ... -retry` y corre el paso 2 |
| 2 | nmap's `/usr/share/nmap/nmap.xsl`, which produces nmap's standard page. An unusable result logs a diagnostic warning. A missing stylesheet logs `WARNING: default nmap XSL not found -alert` | El `/usr/share/nmap/nmap.xsl` de nmap, que produce la página estándar de nmap. Un resultado inutilizable registra una advertencia con el diagnóstico. Si falta la hoja, registra `WARNING: default nmap XSL not found -alert` |
| 3 | A plain page holding the raw XML in a `<pre>` block. It escapes XML with `sed` and logs `WARNING: ... -alert` because the report has no format | Una página simple con el XML crudo en un bloque `<pre>`. Escapa el XML mediante `sed` y registra `WARNING: ... -alert` porque el informe queda sin formato |

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Conversion stops when the XML file is missing or empty. A stylesheet must return zero, produce nonempty HTML and report no compilation error. The converter publishes the result from a temporary file with mode <code>0644</code>. If both stylesheets fail, it writes a plain HTML page containing the escaped XML. Final validation requires an existing, nonempty HTML file.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La conversión se detiene si el XML falta o está vacío. La hoja debe devolver cero, producir HTML no vacío y no registrar errores de compilación. El conversor publica el resultado desde un temporal con modo <code>0644</code>. Si fallan ambas hojas de estilo, escribe una página HTML simple con el XML escapado. La validación final exige un archivo HTML existente y no vacío.
    </td>
  </tr>
</table>

## WEB

---

### REQUIREMENTS

#### Compatibility

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Only tested on Ubuntu 24.04/26.04 LTS. Other versions or distributions are not tested and are used at your own risk.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Solo probado en Ubuntu 24.04/26.04 LTS. Otras versiones o distribuciones no están probadas y se usan bajo tu responsabilidad.
    </td>
  </tr>
</table>

#### Software

- Apache2 with mod_php (not PHP-FPM — the vhost uses `SetHandler application/x-httpd-php`)
- systemd, apache2, apache2-bin, apache2-data, apache2-doc, apache2-utils, libapache2-mod-php, php-cli, php-sqlite3, arp-scan, sqlite3, nmap, iproute2 (`ss`), logrotate, cron, procps, coreutils, findutils, util-linux, python3, zip, unzip, grep, diffutils, sed, libc-bin

`nwatchsetup.sh --install` and `--update` install the missing ones. `--uninstall` shows a warning with everything that will be deleted, asks to proceed and then requires typing `YES` in uppercase. Any other answer cancels the whole uninstall. It never uninstalls APT packages: other projects and the system may share them.

`nwatchsetup.sh --install` y `--update` instalan los que falten. `--uninstall` muestra una advertencia con todo lo que se eliminará, pide confirmar y luego exige escribir `YES` en mayúsculas. Cualquier otra respuesta cancela toda la desinstalación. Nunca desinstala paquetes APT, porque otros proyectos y el sistema pueden compartirlos.

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Optional:</strong> <code>avahi-utils</code> (mDNS) and <code>nbtscan</code> (NetBIOS) can improve the <code>Hostname</code> column on the LAN tab when a device has no reverse-DNS record. This is common for consumer and IoT devices on home networks. Neither package is required. If they are absent, <code>nwatchlan.sh</code> uses DNS resolution only.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Opcional:</strong> <code>avahi-utils</code> (mDNS) y <code>nbtscan</code> (NetBIOS) pueden mejorar la columna <code>Hostname</code> de la pestaña LAN cuando un dispositivo no tiene un registro DNS reverso. Esto es común en equipos de consumo y dispositivos IoT de redes domésticas. Ninguno es obligatorio. Si no están instalados, <code>nwatchlan.sh</code> usa solo la resolución DNS.
    </td>
  </tr>
</table>

```bash
apt-get install -y avahi-utils nbtscan
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Important</strong>
      <ul>
        <li><code>nginx</code>, <code>lighttpd</code> and <code>caddy</code> must not be installed.</li>
        <li>The web panel listens on port <code>9777</code>, registered by <a href="https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.txt">IANA</a> as Unassigned.</li>
        <li>The VirtualHost only accepts connections from <code>127.0.0.1</code>. Open it at <code>http://localhost:9777/</code> on the server itself, or through a local tunnel (e.g. Cloudflare Tunnel with Zero Trust).</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Importante</strong>
      <ul>
        <li><code>nginx</code>, <code>lighttpd</code> y <code>caddy</code> no deben estar instalados.</li>
        <li>El panel web escucha en el puerto <code>9777</code>, registrado por <a href="https://www.iana.org/assignments/service-names-port-numbers/service-names-port-numbers.txt">IANA</a> como Sin asignar.</li>
        <li>El VirtualHost solo acepta conexiones desde <code>127.0.0.1</code>. Accede en <code>http://localhost:9777/</code> desde el propio servidor, o mediante un túnel local (por ejemplo, Cloudflare Tunnel con Zero Trust).</li>
      </ul>
    </td>
  </tr>
</table>

### HOW TO USE

```bash
git clone --depth=1 https://github.com/maravento/vault.git
cd vault/nmapstack/nwatch

# or

wget -qO gitfolder.py https://raw.githubusercontent.com/maravento/vault/master/scripts/python/gitfolder.py
chmod +x gitfolder.py
python3 gitfolder.py https://github.com/maravento/vault/nmapstack
cd nmapstack/nwatch

# Install
sudo bash nwatchsetup.sh --install

# Update
sudo bash nwatchsetup.sh --update

# Uninstall
sudo bash nwatchsetup.sh --uninstall

# Status
sudo bash nwatchsetup.sh --status

# Backup
sudo bash /var/www/nwatch/tools/nwatchbk.sh

# Interactive menu
sudo bash nwatchsetup.sh
```

### HOW IT WORKS

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Only interfaces with an UP link and global IPv4 are eligible. A single scan candidate is selected automatically; with several, choose one or more interfaces to scan. Virtual interfaces remain excluded from scanning. Management uses a separate LAN selection: automatic with one candidate, or a numbered question with several. Installation aborts with <code>ERROR: ... -abort</code> if the selected LAN has no configured IPv4 address. Select an address when several exist. The network and mask come from that address and its actual prefix. These installers do not configure network interfaces. Scan interfaces are saved in <code>LAN_IFACES</code>; the management interface, selected IPv4 and network are saved separately in <code>MGMT_IFACE</code>, <code>SERVER_IP</code> and <code>NET_CIDR</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Solo son candidatas las interfaces con enlace UP e IPv4 global. Una candidata de escaneo se selecciona automáticamente; con varias, elige una o más interfaces para escanear. Las interfaces virtuales siguen excluidas del escaneo. La administración utiliza una selección LAN separada: automática con una candidata o mediante una pregunta numerada con varias. La instalación aborta con <code>ERROR: ... -abort</code> si LAN no tiene IPv4 configurada. Selecciona una dirección cuando existan varias. La red y máscara proceden de esa dirección y su prefijo real. Estos instaladores no configuran interfaces. Las interfaces de escaneo se guardan en <code>LAN_IFACES</code>; la interfaz de administración, su IPv4 seleccionada y su red se guardan por separado en <code>MGMT_IFACE</code>, <code>SERVER_IP</code> y <code>NET_CIDR</code>.
    </td>
  </tr>
</table>

[<img src="img/nwatch-top.png" width="100%" alt="NWatch dashboard header">](https://www.maravento.com)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      NWatch is a live web dashboard for auditing LAN devices and ports on Linux. It runs independently of the on-demand Windows and Linux scan-and-report tools described above. Two background daemons provide the data: one discovers LAN devices with periodic <code>arp-scan</code> runs; the other audits TCP and UDP ports in one of two modes. <strong>Server</strong> mode (the default) reads the server's listening sockets without probing. <strong>Target</strong> mode scans a selected external host with Nmap in near real time. Only one port mode runs at a time, keeping results from the two sources separate. The dashboard is available at <code>localhost</code> and has two tabs: <strong>LAN</strong> shows devices and their online/offline status; <strong>Ports</strong> shows open and closed ports for the server or target. History is stored in a local SQLite database.
    </td>
    <td style="width: 50%; vertical-align: top;">
      NWatch es un panel web para auditar dispositivos LAN y puertos en Linux. Funciona de forma independiente de las herramientas de escaneo e informes bajo demanda para Windows y Linux descritas arriba. Dos demonios en segundo plano recopilan los datos: uno descubre dispositivos LAN mediante ejecuciones periódicas de <code>arp-scan</code>; el otro audita puertos TCP y UDP en uno de dos modos. El modo <strong>Server</strong> (predeterminado) lee los sockets en escucha del servidor sin sondearlos. El modo <strong>Target</strong> escanea casi en tiempo real un host externo seleccionado mediante Nmap. Solo se ejecuta un modo de puertos a la vez, para mantener separados los resultados de ambas fuentes. El panel está disponible en <code>localhost</code> y tiene dos pestañas: <strong>LAN</strong> muestra los dispositivos y su estado online/offline; <strong>Ports</strong> muestra los puertos abiertos y cerrados del servidor o del host seleccionado. El historial se guarda en una base de datos SQLite local.
    </td>
  </tr>
</table>

[![Image](img/nwatch.png)](https://www.maravento.com)

#### Runtime Files

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The daemons create the following PID files at runtime. See REPOSITORY STRUCTURE for installed paths and permissions.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Los demonios crean los siguientes archivos PID durante la ejecución. Consulte REPOSITORY STRUCTURE para ver las rutas instaladas y sus permisos.
    </td>
  </tr>
</table>

```
/run/                       # PID files, used by start/stop/status
├── nwatchlan.pid             # nwatchlan.sh
└── nwatchports.pid           # nwatchports.sh
```

#### Scheduled tasks and logs

##### Log rotation

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Project log: <code>/var/log/nwatch.log</code>. Installation and update configure weekly rotation in <code>/etc/logrotate.d/nwatch</code>, keeping seven previous files plus the active log. Compression starts on the next rotation. Empty logs are not rotated; missing logs are tolerated. The installer also sets <code>weekly</code> and <code>rotate 7</code> in <code>/etc/logrotate.d/apache2</code>, backing it up first. Squid keeps its own policy.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Log del proyecto: <code>/var/log/nwatch.log</code>. La instalación y la actualización configuran rotación semanal en <code>/etc/logrotate.d/nwatch</code>. Se conservan siete archivos anteriores y el activo. La compresión comienza en la siguiente rotación. Los logs vacíos no se rotan; los ausentes se toleran. El instalador también fija <code>weekly</code> y <code>rotate 7</code> en <code>/etc/logrotate.d/apache2</code>, con respaldo previo. Squid conserva su propia política.
    </td>
  </tr>
</table>

##### Project schedule

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>nwatchsetup.sh</code> stores all project cron jobs in <code>/etc/cron.d/nwatch</code>. Adding or removing a job changes only that file, leaving other projects' cron jobs untouched. <code>--uninstall</code> removes the file. The installer does not read or modify root's crontab.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>nwatchsetup.sh</code> guarda todas las tareas cron del proyecto en <code>/etc/cron.d/nwatch</code>. Al agregar o quitar una tarea, solo modifica ese archivo; las tareas de otros proyectos quedan intactas. <code>--uninstall</code> elimina el archivo. El instalador no lee ni modifica el crontab de root.
    </td>
  </tr>
</table>

#### nwatchbk.sh

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>nwatchbk.sh</code> creates ZIP backups in <code>BACKUP_DIR</code>, which must be <code>/etc/bak/nwatch</code>; any other value aborts. The directory is exclusive to <code>nwatchbk.sh</code>: after publishing an archive, other contents are removed and the three most recent archives are kept. It backs up project files, configuration and a consistent SQLite database snapshot. The installer invokes it before update and uninstall; cron invokes it monthly. A missing or failed backup script aborts update or uninstall before replacing or removing files. A missing, empty or relative <code>BACKUP_DIR</code> aborts the backup.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>nwatchbk.sh</code> crea respaldos ZIP en <code>BACKUP_DIR</code>, que debe ser <code>/etc/bak/nwatch</code>; cualquier otro valor aborta. El directorio es exclusivo de <code>nwatchbk.sh</code>: tras publicar un archivo, elimina el resto del contenido y conserva los tres más recientes. Respalda los archivos del proyecto, la configuración y una copia coherente de SQLite. El instalador lo invoca antes de actualizar y desinstalar; cron lo invoca mensualmente. Si el script de respaldo falta o falla, la actualización o desinstalación aborta antes de reemplazar o eliminar archivos. Una clave <code>BACKUP_DIR</code> ausente, vacía o relativa aborta el respaldo.
    </td>
  </tr>
</table>

| Command | Description | Descripción |
|---|---|---|
| `sudo bash /var/www/nwatch/tools/nwatchbk.sh` | Create a backup now | Crear una copia ahora |
| `sudo bash /var/www/nwatch/tools/nwatchbk.sh --install` | Register the `@monthly` cron entry | Registrar la entrada mensual en cron |
| `sudo bash /var/www/nwatch/tools/nwatchbk.sh --uninstall` | Remove the cron entry, keeping the archives | Quitar la entrada de cron, conservando los archivos |
| `sudo bash /var/www/nwatch/tools/nwatchbk.sh --restore` | Restore a backup chosen from the list | Restaurar una copia elegida de la lista |

##### Restore

| Description | Descripción |
|---|---|
| **Steps**. `--restore` lists the backups by date and asks you to choose one; Enter cancels. It shows what it replaces and asks you to type `RESTORE`. It then makes a new backup and stops if that fails. Nwatch must be installed. It works even if `nwatch.env` is missing or damaged. | **Pasos**. `--restore` lista las copias por fecha y pide elegir una; Enter cancela. Muestra lo que reemplaza y pide escribir `RESTORE`. Después hace una copia nueva y se detiene si esta falla. Nwatch debe estar instalado. Funciona aunque `nwatch.env` falte o esté dañado. |
| **Restored**. `nwatch.env`, the web panel, the scripts, `ports_mode.conf`, the Apache site, and the project `logrotate` and cron files. | **Se restaura**. `nwatch.env`, el panel web, los scripts, `ports_mode.conf`, el sitio de Apache, y los archivos de `logrotate` y cron del proyecto. |
| **Kept**. The current history of devices and ports, `nwatch.db`. Files that exist now and are not in the backup are also kept. | **Se conserva**. El historial actual de equipos y puertos, `nwatch.db`. También se conservan los archivos que existen hoy y no están en la copia. |
| **Missing or damaged database**. If `nwatch.db` is missing or damaged, it is recovered from the backup. The damaged one is kept as `nwatch.db.damaged`, and only the last one is kept. It is included in the next backups; delete it when you no longer need it. | **Base de datos ausente o dañada**. Si `nwatch.db` falta o está dañado, se recupera de la copia. El dañado se conserva como `nwatch.db.damaged`, y solo se conserva el último. Entra en las copias siguientes; bórrelo cuando ya no lo necesite. |
| **Not restored**. `nwatchbk.sh`, `port_scan_status.conf`, and `ports.conf`, which Apache shares with other sites. If port `9777` is not in `ports.conf`, a warning says to run `nwatchsetup.sh --update`. | **No se restaura**. `nwatchbk.sh`, `port_scan_status.conf` y `ports.conf`, que Apache comparte con otros sitios. Si el puerto `9777` no está en `ports.conf`, un aviso indica ejecutar `nwatchsetup.sh --update`. |
| **Refused**. A damaged backup, one with unexpected files, one whose `nwatch.env` is invalid or has another `BACKUP_DIR`, one whose interfaces do not exist on this server, or one where a folder is a link on only one side. If `SERVER_IP` is not on this server, the backup is restored and a warning asks you to edit it. | **Se rechaza**. Una copia dañada, una con archivos inesperados, una cuyo `nwatch.env` es inválido o tiene otro `BACKUP_DIR`, una cuyas interfaces no existen en este servidor, o una donde una carpeta es un enlace en un solo lado. Si `SERVER_IP` no está en este servidor, la copia se restaura y un aviso pide editarlo. |
| **Interruption**. Both monitors restart and stay running, even if they were stopped. With no connected interface, the start waits up to two minutes. If the restore fails, the message says what to do: repeat it, or choose a known good backup. After a failed restore the chosen backup is kept, so there can be more than three until the next backup or restore that ends well. | **Interrupción**. Los dos monitores se reinician y quedan en marcha, aunque estuvieran detenidos. Sin ninguna interfaz conectada, el arranque espera hasta dos minutos. Si la restauración falla, el mensaje indica qué hacer: repetirla o elegir una copia que haya funcionado. Tras una restauración fallida se conserva la copia elegida; puede haber más de tres hasta el siguiente respaldo o restauración que termine bien. |
| **After a failed update**. A failed `nwatchsetup.sh --update` leaves the project cron file paused, and the monitors and Apache stopped. `--restore` activates the cron file again and starts them. Choose a backup made before the failure: one made during the pause does not include the cron file. `--restore` does not run while `nwatchsetup.sh` is running. | **Después de una actualización fallida**. Un `nwatchsetup.sh --update` fallido deja en pausa el archivo cron del proyecto, y detenidos los monitores y Apache. `--restore` activa de nuevo el archivo cron y los inicia. Elija una copia anterior al fallo: una hecha durante la pausa no incluye el archivo cron. `--restore` no se ejecuta mientras `nwatchsetup.sh` esté en marcha. |

#### nwatchenv.sh

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shared Bash reader installed at <code>/var/www/nwatch/tools/nwatchenv.sh</code>. <code>nwatchlan.sh</code> and <code>nwatchports.sh</code> load it with <code>source</code> and pass their allowed keys. It reads <code>/etc/nwatch/nwatch.env</code> without executing its contents. File permissions and key validation remain in each daemon. <code>nwatchsetup.sh</code> deploys the reader before the daemon scripts during installation and update. Deployment failure aborts the operation. Do not run the reader separately or schedule it in cron.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Lector Bash compartido instalado en <code>/var/www/nwatch/tools/nwatchenv.sh</code>. <code>nwatchlan.sh</code> y <code>nwatchports.sh</code> lo cargan mediante <code>source</code> y pasan sus claves permitidas. Lee <code>/etc/nwatch/nwatch.env</code> sin ejecutar su contenido. Los permisos y la validación de claves permanecen en cada demonio. <code>nwatchsetup.sh</code> despliega el lector antes de los scripts durante la instalación y la actualización. Un fallo de despliegue aborta la operación. No se ejecuta el lector por separado ni se programa en cron.
    </td>
  </tr>
</table>

#### Daemon control

| Command | Description | Descripción |
|---|---|---|
| `sudo bash /var/www/nwatch/tools/nwatchlan.sh --start` | Start the LAN discovery daemon | Iniciar el demonio de descubrimiento LAN |
| `sudo bash /var/www/nwatch/tools/nwatchlan.sh --stop` | Stop the LAN discovery daemon | Detener el demonio de descubrimiento LAN |
| `sudo bash /var/www/nwatch/tools/nwatchlan.sh --status` | Show its status | Mostrar su estado |
| `sudo bash /var/www/nwatch/tools/nwatchports.sh --start` | Start the port watch daemon | Iniciar el demonio de vigilancia de puertos |
| `sudo bash /var/www/nwatch/tools/nwatchports.sh --stop` | Stop the port watch daemon | Detener el demonio de vigilancia de puertos |
| `sudo bash /var/www/nwatch/tools/nwatchports.sh --status` | Show its status | Mostrar su estado |

#### Daemon Configuration

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Both daemons read their poll settings from <code>nwatch.env</code> and write an event row (<code>device_events</code> or <code>port_events</code>) only when a device or port actually changes state, not on every poll cycle.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Ambos demonios leen su configuración de sondeo desde <code>nwatch.env</code> y escriben una fila de evento (<code>device_events</code> o <code>port_events</code>) solo cuando un dispositivo o puerto cambia realmente de estado, no en cada ciclo.
    </td>
  </tr>
</table>

| Variable | Consumer | Default | Meaning |
|----------|--------|---------|---------|
| `BACKUP_DIR` | `nwatchbk.sh` | `/etc/bak/nwatch` | Required backup destination; no other value is accepted. / Destino obligatorio del respaldo; no se acepta otro valor. |
| `LAN_IFACES` | `nwatchlan.sh` | — | Comma-separated interfaces to arp-scan |
| `MGMT_IFACE` | `nwatchsetup.sh` | — | Management interface recorded during installation. Its selected address determines the initial `SERVER_IP` and `NET_CIDR`. / Interfaz de administración registrada durante la instalación. Su dirección seleccionada determina los valores iniciales de `SERVER_IP` y `NET_CIDR`. |
| `NET_CIDR` | `nwatchapi.php` | — | Management subnet accepted by the API. Apache restricts access to `127.0.0.1`. / Subred de administración admitida por la API. Apache restringe el acceso a `127.0.0.1`. |
| `SERVER_IP` | `nwatchports.sh`, `nwatchapi.php` | — | IPv4 of the management interface. `nwatchports.sh` uses it to identify server-mode records. A missing or empty key aborts before polling |
| `LAN_POLL_INTERVAL` | `nwatchlan.sh` | `60` (seconds) | Wait after each complete scan cycle. / Espera después de cada ciclo completo de escaneo. |
| `NWATCH_DB_TIMEOUT_MS` | `nwatchlan.sh`, `nwatchports.sh`, `nwatchapi.php` | `5000` (milliseconds) | SQLite lock wait, written automatically without questions. Positive integer without leading zeros. Changing this default is not recommended. / Espera por bloqueos SQLite, escrita automáticamente sin preguntas. Entero positivo sin ceros iniciales. No se recomienda modificarlo. |
| `LAN_OFFLINE_GRACE` | `nwatchlan.sh` | `3` (polls) | Consecutive missed polls before marking a device offline |
| `PORT_POLL_INTERVAL` | `nwatchports.sh` | `30` (seconds) | Wait after each complete poll cycle. / Espera después de cada ciclo completo de sondeo. |
| `PURGE_CLOSED_AFTER_HOURS` | `nwatchports.sh` | `6` (hours) | How long closed ports are kept before being purged |

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      On start, <code>nwatchlan.sh</code> waits up to 2 minutes for at least one interface in <code>LAN_IFACES</code> to report link state <code>UP</code> before scanning — needed for <code>@reboot</code>, since bonded/aggregated interfaces can come up later than the LAN's physical NICs. If none is up after 2 minutes, the daemon starts anyway and keeps retrying each interface every poll cycle.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Al iniciar, <code>nwatchlan.sh</code> espera hasta 2 minutos a que al menos una interfaz de <code>LAN_IFACES</code> reporte estado de enlace <code>UP</code> antes de escanear — necesario para <code>@reboot</code>, porque las interfaces bonded/agregadas pueden tardar más en estar listas que las NIC físicas de la LAN. Si ninguna está lista tras 2 minutos, el demonio arranca de todos modos y sigue reintentando cada interfaz en cada ciclo.
    </td>
  </tr>
</table>

#### Installer behavior

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer lists scan candidates with an UP link and global IPv4, excluding the names listed below. It automatically selects a single candidate and asks when several remain. When prompted, choose one or more <strong>scan interfaces</strong> by entering their numbers, separated by commas (for example, <code>1,2</code>). This is useful on servers with both LAN and WAN interfaces because <code>nwatchlan.sh</code> scans each selected interface during every cycle. Management is selected separately: automatically with one UP+IPv4 candidate, or by number with several. The web panel uses this interface's IP address to authorize access, so choose your LAN or admin interface, never WAN. The installer then deploys the web dashboard and both daemons, and starts them automatically. Both daemons provide the dashboard data.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador muestra candidatas de escaneo con enlace UP e IPv4 global, excluyendo los nombres indicados abajo. Selecciona automáticamente una candidata y pregunta cuando quedan varias. Cuando se solicite, elija una o más <strong>interfaces de escaneo</strong> e ingrese sus números separados por comas (por ejemplo, <code>1,2</code>). Esto es útil en servidores con interfaces LAN y WAN, porque <code>nwatchlan.sh</code> escanea cada interfaz seleccionada en todos los ciclos. La administración se selecciona por separado: automáticamente con una candidata UP+IPv4 o mediante su número con varias. El panel usa la dirección IP de esa interfaz para autorizar el acceso; elija una interfaz LAN o de administración, nunca la WAN. Por último, el instalador implementa el panel web y los dos demonios, y los inicia automáticamente. Ambos demonios proporcionan los datos del panel.
    </td>
  </tr>
</table>

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Interfaces named <code>lo</code>, <code>docker*</code>, <code>br-*</code>, <code>veth*</code>, <code>virbr*</code>, <code>tun*</code>, <code>tap*</code>, or <code>wg*</code> are excluded from the scan selector. The management selector excludes only loopback and requires an UP link with global IPv4. They are not useful <code>arp-scan</code> targets and would clutter the list on servers running Docker, libvirt, or a VPN.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Las interfaces llamadas <code>lo</code>, <code>docker*</code>, <code>br-*</code>, <code>veth*</code>, <code>virbr*</code>, <code>tun*</code>, <code>tap*</code> o <code>wg*</code> se excluyen del selector de escaneo. El selector de administración excluye únicamente loopback y exige enlace UP con IPv4 global. No sirven como objetivos de <code>arp-scan</code> y llenarían la lista en servidores con Docker, libvirt o VPN.
    </td>
  </tr>
</table>

> Before installing packages, Nwatch lists the existing files it will change. Enter or Yes accepts `[Y/n]` and saves adjacent `.bak` copies. No cancels installation.
>
> Antes de instalar paquetes, Nwatch enumera los archivos existentes que cambiará. Enter o Sí acepta `[Y/n]` y guarda copias `.bak` junto a los originales. No cancela la instalación.

##### Update & Uninstall

| File | `--update` | `--uninstall` |
|------|-----------|---------------|
| `web/nwatch.conf` | Preserved; VirtualHost ports set to `9777` / Conservado; puertos VirtualHost ajustados a `9777` | ✅ removed |
| `web/index.php`, `lan.html`, `ports.html`, `nwatchapi.php` | ✅ overwritten | ✅ removed |
| `tools/nwatchlan.sh`, `tools/nwatchports.sh` | ✅ overwritten (daemons restarted) | ✅ removed (daemons stopped) |
| `tools/nwatchenv.sh` | ✅ overwritten | ✅ removed |
| `tools/nwatchbk.sh` | ✅ overwritten | ✅ removed |
| `/etc/nwatch/nwatch.env` | ⛔ preserved | ✅ removed |
| `/var/www/nwatch/data/nwatch.db`, `ports_mode.conf`, `port_scan_status.conf` | ⛔ preserved | ✅ removed |

##### Status

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shows daemon status, the listener on port <code>9777</code>, and the last ten lines of <code>/var/log/nwatch.log</code>. Also shows configured interfaces, the selected ports mode and target, and device and port counts. Port counts include only the active mode, with all its stored targets.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Muestra el estado de los demonios, la escucha del puerto <code>9777</code> y las últimas diez líneas de <code>/var/log/nwatch.log</code>. También muestra las interfaces configuradas, el modo y destino seleccionados, y los recuentos de dispositivos y puertos. El recuento de puertos incluye solo el modo activo, con todos sus destinos almacenados.
    </td>
  </tr>
</table>

#### LAN Field Reference

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      These are the <code>Vendor</code> and <code>Hostname</code> values shown when NWatch cannot resolve a value. Vendor data comes from <code>arp-scan</code>'s MAC OUI lookup. Hostname resolution uses DNS, mDNS, and NetBIOS:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Estos son los valores de <code>Vendor</code> y <code>Hostname</code> cuando NWatch no puede resolverlos. El fabricante se obtiene del lookup OUI de MAC de <code>arp-scan</code>. La resolución del nombre usa DNS, mDNS y NetBIOS:
    </td>
  </tr>
</table>

| Value | Meaning |
|-------|---------|
| `(Unknown)` | The MAC has a real, manufacturer-assigned OUI, but it isn't in `arp-scan`'s vendor database (`ieee-oui.txt`). |
| `(Unknown: locally administered)` | The MAC's "locally administered" bit is set — it was never assigned by a manufacturer at all (common with Wi-Fi privacy MAC randomization, VMs, containers). There's no vendor to look up. |
| `-` (Hostname) | Reverse DNS, mDNS, and NetBIOS (the ones installed) all failed to resolve a name for that IP. |

#### Export

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The <strong>LAN</strong> and <strong>Ports</strong> tabs each have an <code>⬇ Export</code> button. It downloads the visible rows in CSV, Excel, or JSON format, after search and filters, in the current sort order. Export runs in the browser and sends no request to the server.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Las pestañas <strong>LAN</strong> y <strong>Ports</strong> tienen un botón <code>⬇ Export</code>. Permite descargar las filas visibles en formato CSV, Excel o JSON, después de aplicar la búsqueda y los filtros, y en el orden actual. La exportación se ejecuta en el navegador y no envía solicitudes al servidor.
    </td>
  </tr>
</table>

<p align="center"><img src="img/nwatch-export.png" width="110" alt="NWatch export menu with CSV, Excel, and JSON options"><br>Export menu: CSV, Excel, and JSON.<br>Menú de exportación: CSV, Excel y JSON.</p>

#### Ports Modes

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The Ports tab audits TCP and UDP ports in one of two modes. Switch modes with the browser's mode selector and Apply button, or from the command line. Only one mode runs at a time. Switching preserves the other mode's history but stops polling it.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La pestaña Ports audita puertos TCP y UDP en uno de dos modos. Puede cambiar de modo con el selector y el botón Apply del navegador, o desde la línea de comandos. Solo se ejecuta un modo a la vez. Al cambiar, se conserva el historial del otro modo, pero deja de actualizarse.
    </td>
  </tr>
</table>

| Mode | Default | What it does | Poll method |
|------|---------|---------------|-------------|
| **Server** | ✅ yes | Watches this server's own listening TCP and UDP ports | `ss -tulnp` (reads the kernel's socket table directly — not a scan, includes the owning process when available) |
| **Target** | no | Watches a single external host you choose | `nmap -Pn -sT -sU -F -T4 --defeat-icmp-ratelimit --min-rtt-timeout 500ms --host-timeout 60s` (top ~100 common TCP + UDP ports, skips host-discovery so a target dropping ICMP still gets scanned) every poll cycle |

##### Switching Modes

```bash
sudo bash /var/www/nwatch/tools/nwatchports.sh --mode server
sudo bash /var/www/nwatch/tools/nwatchports.sh --mode target 192.168.1.10
sudo bash /var/www/nwatch/tools/nwatchports.sh --list
```

| Description | Descripción |
|---|---|
| Clicking Apply (or running `--mode target`) writes the new mode or target to `ports_mode.conf`; it does not start a scan immediately. The background loop reads the change on its next cycle. It first completes any current cycle, then waits `PORT_POLL_INTERVAL` (30 seconds by default). The table may remain empty during that time. The browser's `Refresh: 15s` setting controls a separate poll of the database; it does not run the scan. | Al hacer clic en Apply (o ejecutar `--mode target`), se guarda el nuevo modo o destino en `ports_mode.conf`; el escaneo no comienza de inmediato. El ciclo en segundo plano lee el cambio al iniciar el siguiente ciclo. Primero termina el ciclo actual y después espera `PORT_POLL_INTERVAL` (30 segundos por defecto). Durante ese tiempo, la tabla puede aparecer vacía. El ajuste `Refresh: 15s` del navegador actualiza por separado los datos de la base de datos; no ejecuta el escaneo. |
| **Display delay:** Add the remaining current cycle, the configured wait, the new scan, and the browser refresh interval. Nmap uses `--host-timeout 60s` for each target host; this does not bound the complete mode-switch delay. | **Demora de visualización:** Sume el ciclo actual pendiente, la espera configurada, el nuevo escaneo y el intervalo de actualización del navegador. Nmap utiliza `--host-timeout 60s` por host de destino; esto no limita la demora total del cambio de modo. |
| **ICMP is not required (Target mode).** The scan uses `-Pn`, which skips host discovery and ping. The target's firewall does not need to allow ICMP echo for port detection; TCP and UDP probes are sent directly. | **No se requiere ICMP (modo Target).** El escaneo usa `-Pn`, que omite el descubrimiento del host y el ping. El firewall del destino no necesita permitir ICMP echo para detectar sus puertos; los sondeos TCP y UDP se envían directamente. |
| **Slow UDP services (Target mode).** Nmap waits at least 500 ms for each reply. A UDP service that answers later may not be detected and is shown as closed. | **Servicios UDP lentos (modo Target).** Nmap espera al menos 500 ms cada respuesta. Un servicio UDP que responda más tarde puede no detectarse y mostrarse como cerrado. |

| Empty-table message | When it shows |
|----------------------|---------------|
| `Scanning ports. Wait...` | Right after clicking Apply, until the first row for the new mode/target arrives. |
| `No Open Ports` | Table is empty and either no mode/target was just applied, or `nwatchports.sh` confirmed a completed scan (via `port_scan_status.conf`) that found nothing. |
| `No ports match the current filters` | There is data, but the search box or Status/Protocol filters exclude every row. |

##### Port Scan Results

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      In Target mode, NWatch shows a scan summary and the ports reported by Nmap. If the scan finds no open ports, the table displays <code>No Open Ports</code>. Otherwise, each row shows the host, port, protocol, detected service, status, and scan time.
    </td>
    <td style="width: 50%; vertical-align: top;">
      En modo Target, NWatch muestra un resumen del escaneo y los puertos reportados por Nmap. Si no hay puertos abiertos, la tabla muestra <code>No Open Ports</code>. Si se encuentran puertos, cada fila indica el host, el puerto, el protocolo, el servicio detectado, el estado y la hora del escaneo.
    </td>
  </tr>
</table>

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>No open ports / Sin puertos abiertos</strong><br> <img src="img/nwatch-scan-noports.png" width="100%" alt="NWatch port scan completed with no open ports">
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Open ports found / Puertos abiertos encontrados</strong><br> <img src="img/nwatch-scan-ports.png" width="100%" alt="NWatch port scan showing detected open ports">
    </td>
  </tr>
</table>

##### Ports Displayed

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Open ports and recently closed ports:</strong> <code>listPorts</code> returns all currently <strong>open</strong> ports and <strong>closed</strong> ports from the last 6 hours. This is the same period that <code>nwatchports.sh</code> uses to remove old closed rows (<code>PURGE_CLOSED_AFTER_HOURS</code>). As a result, the UI's <code>Closed</code> filter matches the rows in <code>port_scan_state</code> and does not show stale data. Without this limit, Server mode could add thousands of short-lived ports each day from mDNS/SSDP discovery, browser helper processes, and even this project's <code>nbtscan</code> calls. That buildup made the Ports tab take several seconds to create the table. Older events are excluded from this view but remain available in <code>port_events</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Puertos abiertos y puertos cerrados recientes:</strong> <code>listPorts</code> devuelve todos los puertos <strong>abiertos</strong> y los <strong>cerrados</strong> durante las últimas 6 horas. Es el mismo periodo que usa <code>nwatchports.sh</code> para eliminar filas cerradas antiguas (<code>PURGE_CLOSED_AFTER_HOURS</code>). Así, el filtro <code>Closed</code> muestra los registros que siguen en <code>port_scan_state</code>, sin datos antiguos. Sin este límite, el modo Server podría acumular miles de puertos efímeros al día por el descubrimiento mDNS/SSDP, los procesos auxiliares del navegador e incluso las llamadas a <code>nbtscan</code> de este proyecto. Esa acumulación hacía que la pestaña Ports tardara varios segundos en crear la tabla. Los eventos anteriores no aparecen en esta vista, pero siguen disponibles en <code>port_events</code>.
    </td>
  </tr>
</table>

##### Target Mode Authorization

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Target mode performs an active port scan.</strong> Use it only on hosts you own or have explicit permission to audit. The same requirement applies to the Nmap-based Windows and Linux tools described above.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>El modo Target realiza un escaneo activo de puertos.</strong> Úselo solo con hosts propios o que tenga autorización expresa para auditar. Este requisito también aplica a las herramientas para Windows y Linux basadas en Nmap, descritas arriba.
    </td>
  </tr>
</table>

#### CSRF Protection

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>CSRF protection:</strong> The Ports tab's mode-switch form does not require a login; the VirtualHost only accepts connections from <code>127.0.0.1</code>. The state-changing POST request includes a per-session CSRF token. The server accepts the request only when the form was loaded from the page first.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Protección CSRF:</strong> El formulario para cambiar de modo en la pestaña Ports no requiere iniciar sesión; el VirtualHost solo acepta conexiones desde <code>127.0.0.1</code>. La solicitud POST que cambia el estado incluye un token CSRF por sesión. El servidor solo la acepta si el formulario se cargó antes desde la página.
    </td>
  </tr>
</table>

### UPDATE CHECKS

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">Nwatch checks Apache port <code>9777</code> during update and adds a missing <code>Listen</code>. It aligns the installed VirtualHost port and validates Apache before resuming services.</td>
    <td style="width: 50%; vertical-align: top;">Nwatch comprueba el puerto <code>9777</code> de Apache durante la actualización y añade el <code>Listen</code> ausente. Ajusta el puerto del VirtualHost instalado y valida Apache antes de reanudar los servicios.</td>
  </tr>
</table>

| Step | Description | Descripción |
|---|---|---|
| Before copying | The installer checks all required source files and destinations, write access, available space, immutable attributes and relevant locks. | El instalador comprueba todos los orígenes y destinos, escritura, espacio disponible, atributos inmutables y bloqueos relevantes. |
| Backup | The installer invokes `nwatchbk.sh`. If `nwatchbk.sh` fails, the installer aborts before pausing consumers or replacing files, without writing `done`. | El instalador invoca `nwatchbk.sh`. Si `nwatchbk.sh` falla, el instalador aborta antes de pausar procesos o reemplazar archivos, sin escribir `done`. |
| Pause | The installer pauses its cron file and stops affected services and daemons. It verifies they have stopped and waits for running jobs before replacing files. If a pause fails before any replacement, the installer attempts to resume the previous consumers and schedule. | El instalador pausa su archivo cron y detiene los servicios y demonios afectados. Comprueba su detención y espera que terminen las tareas en ejecución antes de reemplazar archivos. Si falla una pausa antes de reemplazar archivos, el instalador intenta reanudar los procesos y la programación anteriores. |
| Copy | The installer repeats the checks immediately before copying. It verifies every replacement and its file contents. If a replacement fails, it aborts without `done`; it does not resume the consumers or restore the backup. The paused schedule remains at `/etc/cron.d/nwatch.update-disabled`. | El instalador repite las comprobaciones inmediatamente antes de copiar. Comprueba cada reemplazo y el contenido copiado. Si falla un reemplazo, aborta sin `done`; no reanuda los procesos ni restaura el respaldo. La programación pausada permanece en `/etc/cron.d/nwatch.update-disabled`. |
| Finish | The installer regenerates its complete cron file and resumes the consumers that were active. It writes `done` only after successful completion. | El instalador regenera su archivo cron completo y reanuda los procesos que estaban activos. Escribe `done` únicamente si termina correctamente. |

```bash
2026-10-28 15:35:09 INFO: nwatchsetup start...
2026-10-28 15:35:09 INFO: nwatchbk start...
2026-10-28 15:35:18 INFO: backup written to nwatchbk_20261028_153509.zip
2026-10-28 15:35:18 INFO: nwatchbk done
2026-10-28 15:35:19 INFO: nwatchlan start...
2026-10-28 15:35:19 INFO: Stopping nwatchlan...
2026-10-28 15:35:20 INFO: nwatchlan stopped (PID 2965731)
2026-10-28 15:35:20 INFO: nwatchlan done
2026-10-28 15:35:21 INFO: nwatchports start...
2026-10-28 15:35:21 INFO: Stopping nwatchports...
2026-10-28 15:35:22 INFO: nwatchports stopped (PID 2966130)
2026-10-28 15:35:22 INFO: nwatchports done
2026-10-28 15:35:23 INFO: updated index.php
2026-10-28 15:35:23 INFO: updated lan.html
2026-10-28 15:35:23 INFO: updated nwatchapi.php
2026-10-28 15:35:23 INFO: updated ports.html
2026-10-28 15:35:23 INFO: updated nwatchenv.sh
2026-10-28 15:35:23 INFO: updated nwatchlan.sh
2026-10-28 15:35:23 INFO: updated nwatchports.sh
2026-10-28 15:35:23 INFO: updated nwatchbk.sh
2026-10-28 15:35:23 INFO: updated /etc/logrotate.d/nwatch
2026-10-28 15:35:23 INFO: logrotate.d/apache2 replaced, .bak kept -fixed
2026-10-28 15:35:23 INFO: nwatchlan start...
2026-10-28 15:35:23 INFO: interface: eno1=UP
2026-10-28 15:35:23 INFO: interface: eno2=UP
2026-10-28 15:35:23 INFO: Interfaces: eno1,eno2
2026-10-28 15:35:23 INFO: Interval: 60s
2026-10-28 15:35:23 INFO: Offline grace: 3 polls
2026-10-28 15:35:23 INFO: Database: /var/www/nwatch/data/nwatch.db
2026-10-28 15:35:23 INFO: nwatchlan started with PID 3020595
2026-10-28 15:35:23 INFO: nwatchlan done
2026-10-28 15:35:24 INFO: nwatchports start...
2026-10-28 15:35:24 INFO: Mode: server
2026-10-28 15:35:24 INFO: Interval: 30s
2026-10-28 15:35:24 INFO: Database: /var/www/nwatch/data/nwatch.db
2026-10-28 15:35:24 INFO: nwatchports started with PID 3020638
2026-10-28 15:35:24 INFO: nwatchports done
2026-10-28 15:35:24 INFO: nwatch updated
2026-10-28 15:35:24 INFO: nwatchsetup done
```

## SCRIPT LOG DETAILS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>/var/log/nreport.log</code> is cleared on every run and is not rotated. <code>nwatchsetup.log</code>, beside <code>nwatchsetup.sh</code>, is cleared when the installer starts. Both Nwatch daemons share <code>/var/log/nwatch.log</code>, owned by <code>root:root</code> with permissions <code>640</code>. Installation and update configure weekly rotation; uninstall removes <code>/etc/logrotate.d/nwatch</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>/var/log/nreport.log</code> se vacía en cada ejecución y no se rota. <code>nwatchsetup.log</code>, junto a <code>nwatchsetup.sh</code>, se vacía al iniciar el instalador. Ambos demonios Nwatch comparten <code>/var/log/nwatch.log</code>, con propietario <code>root:root</code> y permisos <code>640</code>. La instalación y actualización configuran rotación semanal; la desinstalación elimina <code>/etc/logrotate.d/nwatch</code>.
    </td>
  </tr>
</table>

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
