<!--
Gateproxy documentation
FILE: gateproxy/README.md
-->

# [Gateproxy](https://github.com/maravento)

[![status-beta](https://img.shields.io/badge/status-beta-magenta.svg)](https://github.com/maravento/vault)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     <b>Gateproxy</b> is a project focused on LAN access control for small and medium-sized businesses. It integrates proxy, firewall, DHCP, DNS, Samba, traffic control, intrusion detection, backups and web administration tools through a common installer. Its modular design lets you choose the services each environment needs and use its component projects separately or together.
    </td>
    <td style="width: 50%; vertical-align: top;">
     <b>Gateproxy</b> es un proyecto orientado al control de acceso en redes LAN de pequeñas y medianas empresas. Integra proxy, firewall, DHCP, DNS, Samba, control de tráfico, detección de intrusiones, respaldos y herramientas de administración web mediante un instalador común. Su diseño modular permite elegir los servicios que necesita cada entorno y utilizar los proyectos que lo componen por separado o conjuntamente.
    </td>
  </tr>
</table>

<!-- markdownlint-disable MD033 -->

## REQUIREMENTS

---

### Compatibility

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

### Network

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Installation requires the following:</p>
      <ul>
        <li>Two distinct wired interfaces, WAN and LAN, must have an UP link and configured global IPv4.</li>
        <li>No interface may be named <code>eth0</code>; the installer aborts if it finds one.</li>
        <li>Internet access is required when installing or updating packages and downloading components.</li>
        <li>Netplan and systemd-networkd must be available. An active NetworkManager also requires nmcli for the transition.</li>
      </ul>
      <p>The operation continues if the applicable requirements above are met; otherwise, it aborts.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>La instalación requiere lo siguiente:</p>
      <ul>
        <li>Se requieren dos interfaces cableadas distintas, WAN y LAN, con enlace UP e IPv4 global configurada.</li>
        <li>Ninguna interfaz puede llamarse <code>eth0</code>; el instalador aborta si la encuentra.</li>
        <li>Se requiere Internet para instalar o actualizar paquetes y descargar componentes.</li>
        <li>Netplan y systemd-networkd deben estar disponibles. Si NetworkManager está activo, también se requiere nmcli para la transición.</li>
      </ul>
      <p>La operación continúa si se cumplen los requisitos anteriores que correspondan; de lo contrario, aborta.</p>
    </td>
  </tr>
</table>

### Hardware

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>CPU: 4+ cores (≥ 3.0 GHz)</li><li>NIC: 2 (WAN &amp; LAN)</li><li>RAM: 12+ GB (4 GB cache_mem)</li><li>Storage: space for the 100000 MB rock cache, plus the operating system and other services</li></ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>CPU: 4+ núcleos (≥ 3.0 GHz)</li><li>Interfaces de red: 2 (WAN y LAN)</li><li>RAM: 12+ GB (4 GB cache_mem)</li><li>Almacenamiento: espacio para la caché rock de 100000 MB, además del sistema operativo y los demás servicios</li></ul>
    </td>
  </tr>
</table>

## REPOSITORY STRUCTURE

---

```
gateproxy/
├── conf/                           # service configuration templates
│   ├── fail2ban/
│   │   ├── jail.local              # deployed to: /etc/fail2ban/jail.local
│   │   └── ntfy.conf               # deployed to: /etc/fail2ban/action.d/ntfy.conf
│   ├── netplan/
│   │   └── 00-networkd.yaml        # deployed to: /etc/netplan/00-networkd.yaml [0600 root:root]
│   ├── squid/
│   │   ├── acl/                    # Squid list templates, copied to /etc/squid/acl only when missing [0644 root:root]
│   │   └── squid.conf              # deployed to: /etc/squid/squid.conf [0644 root:root]
│   ├── ttyd/
│   │   └── ttyd.service            # deployed to: /etc/systemd/system/ttyd.service [0644 root:root]
│   └── webmin/
│       └── text-editor.wbm         # Webmin Text Editor module
├── scr/                            # deployed to: /etc/scr [0755 root:root]
│   ├── bkconf.sh                   # configuration backup [0750 root:root]
│   ├── iptables.sh                 # firewall rules and ipsets [0750 root:root]
│   ├── killswitch.sh               # emergency traffic block [0750 root:root]
│   └── serverboot.sh               # service startup and restart [0750 root:root]
└── gpsetup.sh                      # installer
```

### Additional Installed Paths

```text
etc/
├── acl/                            # administrator ACL directory [0700 root:root]
├── cron.d/
│   └── gateproxy                   # scheduled tasks [0644 root:root]
├── gateproxy/                      # configuration directory [0750 root:root]
│   └── gateproxy.env               # generated configuration [0640 root:root]
├── logrotate.d/
│   └── iptables                    # firewall log rotation [0644 root:root]
└── squid/
    └── acl/                        # Squid ACL directory [0755 root:root]
```

## HOW TO USE

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Run the following command on a fresh installation. GateProxy replaces system files without asking for confirmation, and aborts if an essential component is already installed. The script must be executed as root or with <code>sudo</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Ejecute el siguiente comando en una instalación limpia. GateProxy reemplaza archivos del sistema sin pedir confirmación y aborta si ya existe un componente esencial. El script debe ejecutarse como root o con <code>sudo</code>.
    </td>
  </tr>
</table>

```bash
wget -qO gpsetup.sh https://raw.githubusercontent.com/maravento/vault/master/gateproxy/gpsetup.sh && sudo bash gpsetup.sh
```

### Interface Names

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     To identify the correct interface names before running the installer, use:
    </td>
    <td style="width: 50%; vertical-align: top;">
     Para identificar los nombres correctos de interfaces antes de ejecutar el instalador, use:
    </td>
  </tr>
</table>

```bash
join <(ip -o -br link | sort) <(ip -o -br addr | sort) | awk '$2=="UP" {print $1,$6,$3}' | sed -Ee 's./[0-9]+..'
```

### Shell Aliases

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Added to <code>~/.bashrc</code> for the local user.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Agregados al <code>~/.bashrc</code> del usuario local.
    </td>
  </tr>
</table>

```bash
alias upgrade   # full system upgrade (apt + aptitude + snap)
alias server    # run /etc/scr/serverboot.sh
alias cleaner   # run /etc/scr/cleaner.sh
```

### Verification

```bash
# Check running/failed services
systemctl list-units --type service --state running,failed

# Check iptables rules
iptables -nvL
iptables -nvL -t nat
iptables -nvL -t mangle

# Check active ipsets
ipset list -n

# Check listening sockets
ss -ltuna

# Check Squid cache
curl http://localhost:3128/squid-internal-mgr/info

# Check WPAD/PAC
curl http://SERVER_IP:18800/wpad.pac
```

## HOW IT WORKS

---

### Installer Behavior

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      After installation, the installer waits for ENTER. It then removes the downloaded GateProxy directory, schedules its own deletion and reboots the system.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Al terminar la instalación, el instalador espera que pulse ENTER. Después elimina el directorio descargado de GateProxy, programa su propia eliminación y reinicia el sistema.
    </td>
  </tr>
</table>

![Gateproxy](https://raw.githubusercontent.com/maravento/vault/master/gateproxy/img/gateproxy.png)

#### Network configuration

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>The installer validates the final Netplan configuration with WAN DHCP and a static LAN IPv4. It stops and disables NetworkManager globally, enables and starts systemd-networkd, and runs netplan apply once.</li>
        <li>Before invoking PyDHCP, it verifies WAN/LAN IPv4, the static LAN and Internet connectivity. PyDHCP retains its own static-LAN and DNS-conflict checks.</li>
        <li>Existing YAML and cloud network configuration are protected with .bak copies. A transition failure restores the configuration, service activation/enabled states and previously active NetworkManager connections. An incomplete restore reports an error; this does not reverse the entire installation.</li>
        <li>The transition is integrated; <code>nic.sh</code> is downloaded only to install the Webmin module. python3-yaml is installed for final Netplan validation.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>El instalador valida la configuración final de Netplan con WAN DHCP e IPv4 estática en la LAN. Detiene y deshabilita NetworkManager globalmente, habilita e inicia systemd-networkd y ejecuta netplan apply una vez.</li>
        <li>Antes de ejecutar PyDHCP, verifica las IPv4 WAN/LAN, la LAN estática y la conexión a Internet. PyDHCP conserva sus verificaciones de LAN estática y conflictos DNS.</li>
        <li>Los YAML existentes y la configuración de red cloud se protegen con copias .bak. Un fallo en la transición restaura la configuración, los estados de activación/habilitación de servicios y las conexiones activas de NetworkManager. Una restauración incompleta informa un error; esto no revierte toda la instalación.</li>
        <li>La transición está integrada; <code>nic.sh</code> se descarga solo para instalar el módulo de Webmin. Se instala python3-yaml para validar la configuración final de Netplan.</li>
      </ul>
    </td>
  </tr>
</table>

#### Conflict Checks

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Before installing anything, the script checks for conflicting software already on the system. If any of the aborting checks are present, the installer aborts with instructions to remove them first.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Antes de instalar nada, el script verifica que no haya software en conflicto ya presente. Si detecta alguno de los que abortan, el instalador aborta con instrucciones para removerlo primero.
    </td>
  </tr>
</table>

| Package or port | Description | Descripción |
| :--- | :--- | :--- |
| `python3` | Required dependency: abort installation if it is not installed | Dependencia requerida: abortar la instalación si no está instalado |
| UDP `67` | DHCP port in use, or the check cannot be completed: abort installation | Puerto DHCP ocupado, o la comprobación no puede completarse: abortar la instalación |
| Port `53` | Another DNS server uses `127.0.0.1` or all addresses, or the check cannot be completed: abort installation. `systemd-resolved` does not count | Otro servidor DNS usa `127.0.0.1` o todas las direcciones, o la comprobación no puede completarse: abortar la instalación. `systemd-resolved` no cuenta |
| `bind9`, `pdns-recursor`, `unbound` | DNS: abort before installing packages; pydhcp checks again before its own installation | DNS: abortar antes de instalar paquetes; pydhcp vuelve a comprobar antes de su instalación |
| `isc-dhcp-server`, `kea-dhcp4-server`, `udhcpd` | DHCP: abort installation | DHCP: abortar la instalación |
| `squid`, `squid3`, `squid-openssl` | Proxy: abort installation | Proxy: abortar la instalación |
| `apache2`, `nginx`, `lighttpd`, `caddy` | Web server: abort installation | Servidor web: abortar la instalación |
| `php`, `libapache2-mod-php` | PHP: abort installation | PHP: abortar la instalación |
| `/etc/proxymon`, `/etc/pydhcp`, `/etc/smbstack`, `/etc/uhm` | Project already installed: abort installation | Proyecto ya instalado: abortar la instalación |
| `samba` | File server: abort installation | Servidor de archivos: abortar la instalación |
| `syslog-ng` | Syslog: abort installation | Syslog: abortar la instalación |
| `firewalld`, `fail2ban` | Firewall: abort installation | Firewall: abortar la instalación |
| `snort`, `suricata`, `evebox` | IDS: abort installation | IDS: abortar la instalación |
| `webmin`, `ttyd` | Web admin: abort installation | Administración web: abortar la instalación |
| `exim4` | Mail: abort installation | Correo: abortar la instalación |
| `ufw` | Active firewall: abort installation | Firewall activo: abortar la instalación |
| `dnsmasq` | DHCP/DNS overlap: show a warning | Superposición DHCP/DNS: mostrar una advertencia |

> `ntp`, `ntpdate`, `ntpsec` and `chrony` do not abort the installation. The installer removes them with `apt purge` and replaces them with `systemd-timesyncd`.
>
> `ntp`, `ntpdate`, `ntpsec` y `chrony` no abortan la instalación. El instalador los elimina con `apt purge` y los reemplaza por `systemd-timesyncd`.

> None of the projects that GateProxy installs may exist beforehand. Servicemon and Netplanmgr are Webmin modules, and Suridata requires Suricata. The `webmin` and `suricata` checks cover them.
>
> Ninguno de los proyectos que instala GateProxy puede existir antes. Servicemon y Netplanmgr son módulos de Webmin, y Suridata requiere Suricata. Las comprobaciones de `webmin` y `suricata` los cubren.

#### Log Rotation

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     The installer replaces two rotation policies it does not own. Each existing file is copied to <code>.bak</code> first.
    </td>
    <td style="width: 50%; vertical-align: top;">
     El instalador reemplaza dos políticas de rotación que no le pertenecen. Antes copia cada archivo existente a <code>.bak</code>.
    </td>
  </tr>
</table>

| File | Value | Description | Descripción |
| :--- | :--- | :--- | :--- |
| `/etc/logrotate.d/squid` | `weekly` | Rotation frequency | Frecuencia de rotación |
| `/etc/logrotate.d/squid` | `rotate 7` | Rotated log files retained | Archivos de log rotados conservados |
| `/etc/logrotate.d/squid` | `compress`, `delaycompress`, `missingok`, `notifempty` | Compression and tolerance of missing or empty logs | Compresión y tolerancia de logs ausentes o vacíos |
| `/etc/logrotate.d/squid` | `create 0640 proxy proxy` | Permissions, owner and group of the recreated log | Permisos, propietario y grupo del log recreado |
| `/etc/logrotate.d/apache2` | `weekly` | Rotation frequency; Ubuntu defaults to `daily` | Frecuencia de rotación; Ubuntu utiliza `daily` por defecto |
| `/etc/logrotate.d/apache2` | `rotate 7` | Rotated log files retained; Ubuntu defaults to 14 | Archivos de log rotados conservados; Ubuntu utiliza 14 por defecto |

### Optional Temporary-Memory Mounts

| Function | Description | Descripción |
| :--- | :--- | :--- |
| Default state | These settings are optional and disabled in <code>gpsetup.sh</code>. By default, the installer preserves the existing mounts and adds none of these entries to <code>/etc/fstab</code>. | Estas opciones son voluntarias y están desactivadas en <code>gpsetup.sh</code>. Por defecto, el instalador conserva los montajes existentes y no agrega estas entradas a <code>/etc/fstab</code>. |
| Mount selection | Before running the installer, decide whether to enable an option or leave all disabled. For <code>/tmp</code>, choose either a 2 GB limit or 30% of physical RAM, never both. Check existing <code>fstab</code> entries to avoid duplicate mounts. The read-only <code>/run/shm</code> option is independent and can affect applications that write to shared memory. Files stored in tmpfs are lost on reboot. | Antes de ejecutar el instalador, decida si necesita alguna opción o prefiere mantenerlas todas desactivadas. Para <code>/tmp</code>, elija un límite de 2 GB o el 30 % de la RAM física, nunca ambos. Revise las entradas existentes de <code>fstab</code> para evitar montajes duplicados. La opción de <code>/run/shm</code> en solo lectura es independiente y puede afectar a las aplicaciones que escriben en memoria compartida. Los archivos almacenados en tmpfs se pierden al reiniciar. |
| Enable mounts | To enable an option, download the script and edit its optional mount block before executing it. For the 2 GB option, uncomment all three lines: <code>failure_message</code>, <code>grep</code> and <code>echo</code>. The examples below show the resulting <code>fstab</code> entries. | Para habilitar una opción, descargue el script y edite su bloque de montajes opcionales antes de ejecutarlo. Para la opción de 2 GB, descomente las tres líneas: <code>failure_message</code>, <code>grep</code> y <code>echo</code>. Los ejemplos siguientes muestran las entradas resultantes de <code>fstab</code>. |

```bash
tmpfs /tmp tmpfs defaults,size=2G,nofail,noatime,mode=1777 0 0      # /tmp as tmpfs, 2 GB limit / /tmp como tmpfs, límite de 2 GB
tmpfs /tmp tmpfs defaults,size=30%,nofail,noatime,mode=1777 0 0     # /tmp as tmpfs, 30% of RAM / /tmp como tmpfs, 30 % de la RAM
none /run/shm tmpfs defaults,ro 0 0                                 # read-only shared memory / memoria compartida de solo lectura
```

### Setup Parameters

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     During installation, the script will detect your network interfaces and ask you to confirm or replace the following default values. The selected mask determines the LAN prefix. Configuration files are adapted during installation; the PAC is generated by pydhcp.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Durante la instalación, el script detectará sus interfaces de red y le pedirá confirmar o reemplazar los siguientes valores por defecto. La máscara elegida determina el prefijo LAN. Los archivos se adaptan durante la instalación; el PAC lo genera pydhcp.
    </td>
  </tr>
</table>

| Parameter | Default | Description | Descripción |
| :--- | :---: | :--- | :--- |
| WAN Interface | none (required) | Chosen from a numbered list of detected interfaces, with explicit `y/n` confirmation before continuing. Nothing is typed and there is no silent default | Se elige de una lista numerada de interfaces detectadas, con confirmación explícita `y/n` antes de continuar. No se escribe nada y no hay valor silencioso |
| LAN Interface | none (required) | Same numbered list and confirmation flow as the WAN interface. It cannot be the interface already assigned to WAN | Mismo flujo de lista numerada y confirmación que la interfaz WAN. No puede ser la interfaz ya asignada a WAN |
| Server IP | `192.168.0.10` | Gateway IP assigned to this server | IP del servidor en la LAN |
| Netmask | `255.255.255.0` | Configurable subnet mask. The CIDR prefix is derived from it; `/24` corresponds only to the default | Máscara de subred configurable. El prefijo CIDR se calcula desde ella; `/24` corresponde solo al valor inicial |
| DNS Primary | `1.1.1.2` | Primary upstream passed to the pydhcp installer | DNS externo primario enviado al instalador de pydhcp |
| DNS Secondary | `1.0.0.2` | Secondary upstream passed to the pydhcp installer | DNS externo secundario enviado al instalador de pydhcp |
| Proxy Port | `3128` | Squid proxy port | Puerto del proxy Squid |
| Squid Intercept Port | `3129` | Squid intercept port | Puerto transparente de Squid |

#### Where the Values Go

| Function | Description | Descripción |
| :--- | :--- | :--- |
| Localnet | Localnet (<code>192.168.0.0</code>) is derived from the Server IP and Netmask together, not asked separately. | Localnet (<code>192.168.0.0</code>) se deriva del Server IP y la Netmask en conjunto, no se pregunta por separado. |
| Client DNS | DNS Primary/Secondary are passed to pydhcp, which installs and configures Unbound. pydhcp announces the server IP (<code>SERVER_IP</code>) as client DNS and uses its default local domain. The firewall lets <code>macports</code> devices query only that resolver. | Los DNS Primario/Secundario se envían a pydhcp, que instala y configura Unbound. pydhcp anuncia la IP del servidor (<code>SERVER_IP</code>) como DNS de clientes y utiliza su dominio local predeterminado. El firewall solo permite a los dispositivos de <code>macports</code> consultar ese resolver. |
| Installer configuration | Require two connected wired interfaces. Ask WAN first among interfaces with global IPv4, then LAN among the remaining connected interfaces. Configure LAN through Netplan and verify its selected IPv4/prefix. Save WAN and the optional ntfy topic in <code>gateproxy.env</code>. Other answers replace placeholders or are passed to module installers. Each module writes the same own keys it would write in a standalone installation. | Exige dos interfaces cableadas conectadas. Pregunta WAN primero entre interfaces con IPv4 global y después LAN entre las restantes conectadas. Configura LAN mediante Netplan y verifica su IPv4/prefijo seleccionado. Guarda WAN y el canal ntfy opcional en <code>gateproxy.env</code>. Las otras respuestas sustituyen placeholders o se entregan a los instaladores de módulos. Cada módulo escribe las mismas claves propias que escribiría al instalarse por separado. |

#### gateproxy.env

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer creates <code>/etc/gateproxy/gateproxy.env</code> after verifying the configured interfaces. It contains <code>WAN_IFACE</code>, <code>BACKUP_DIR</code> and <code>NTFY_TOPIC</code>. The backup directory must be <code>/etc/bak/gateproxy</code> and is exclusive to <code>bkconf.sh</code>, which aborts on any other value and deletes other contents after publishing an archive. Other keys may be added when Gateproxy itself needs them; module-specific settings remain in their module configurations. The firewall reads DHCP settings from <code>pydhcp.env</code>; the proxy ports are in the <code>SERVICE PORTS</code> block of <code>iptables.sh</code>. Files are parsed without executing their contents; each required key is checked in its owner file. <code>bkconf.sh</code> includes this directory in its backup. Subsequent changes are made in the configuration owned by the affected module.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador crea <code>/etc/gateproxy/gateproxy.env</code> después de verificar las interfaces configuradas. Contiene <code>WAN_IFACE</code>, <code>BACKUP_DIR</code> y <code>NTFY_TOPIC</code>. El directorio de respaldo debe ser <code>/etc/bak/gateproxy</code> y es exclusivo de <code>bkconf.sh</code>, que aborta con cualquier otro valor y elimina el resto del contenido tras publicar un respaldo. Se pueden añadir otras claves cuando el propio Gateproxy las necesite; los parámetros específicos de módulos permanecen en sus configuraciones. El firewall lee los datos DHCP desde <code>pydhcp.env</code>; los puertos del proxy están en el bloque <code>SERVICE PORTS</code> de <code>iptables.sh</code>. Los archivos se interpretan sin ejecutar su contenido; cada clave requerida se comprueba en el archivo de su propietario. <code>bkconf.sh</code> incluye este directorio en su respaldo. Los cambios posteriores se realizan en la configuración propia del módulo afectado.
    </td>
  </tr>
</table>

```ini
# Network
WAN_IFACE=enp1s0

# Backup
BACKUP_DIR=/etc/bak/gateproxy

# Fail2ban alerts
NTFY_TOPIC=gateproxy-alert-3f9a1c7be2d04856
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>Fail2ban alerts (optional).</strong> The installer asks whether to send each new ban to your phone through <code>ntfy.sh</code>. The default answer is no. If you accept, it generates <code>NTFY_TOPIC</code> and shows it before the final reboot. Install the free ntfy app and subscribe to that topic.<ul><li>Each alert sends the jail name and the banned IP to <code>ntfy.sh</code>, an external service.</li><li>Treat the topic as a shared secret: anyone who knows it can read and publish alerts.</li><li>An empty <code>NTFY_TOPIC</code> disables the alerts. Changes apply to the next ban, without restarting Fail2ban.</li><li>If <code>ntfy.sh</code> does not respond, the ban still applies and the failure is written to the system log as <code>fail2ban-ntfy</code>.</li><li>UHM alerts use their own topic.</li></ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Avisos de Fail2ban (opcional).</strong> El instalador pregunta si quieres recibir cada bloqueo nuevo en el móvil mediante <code>ntfy.sh</code>. La respuesta por defecto es no. Si aceptas, genera <code>NTFY_TOPIC</code> y lo muestra antes del reinicio final. Instala la aplicación gratuita ntfy y suscríbete a ese canal.<ul><li>Cada aviso envía el nombre de la jaula y la IP bloqueada a <code>ntfy.sh</code>, un servicio externo.</li><li>Trata el canal como un secreto compartido: quien lo conozca puede leer y publicar avisos.</li><li>Un <code>NTFY_TOPIC</code> vacío desactiva los avisos. Los cambios se aplican al siguiente bloqueo, sin reiniciar Fail2ban.</li><li>Si <code>ntfy.sh</code> no responde, el bloqueo se aplica igual y el fallo queda en el log del sistema como <code>fail2ban-ntfy</code>.</li><li>Los avisos de UHM usan su propio canal.</li></ul>
    </td>
  </tr>
</table>

### Components

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Gateproxy installs and configures the following components automatically.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Gateproxy instala y configura los siguientes componentes automáticamente.
    </td>
  </tr>
</table>

#### Projects

| Project | Description | Descripción |
| :--- | :--- | :--- |
| [pydhcp](https://github.com/maravento/pydhcp) | DHCP server | Servidor DHCP |
| [smbstack](https://github.com/maravento/smbstack) | Samba file server | Servidor de archivos Samba |
| [proxymon](https://github.com/maravento/proxymon) | Bandwidth monitoring and quotas | Monitoreo de ancho de banda y cuotas |
| [suridata](https://github.com/maravento/vault/tree/master/suridata) | Suricata IDS with ipset blocking | IDS Suricata con bloqueo ipset |

> Each project is installed and configured by its own installer, and documents its own behavior, configuration and limits. Gateproxy only supplies the network values and consumes the results.
>
> Cada proyecto se instala y configura con su propio instalador, y documenta su comportamiento, configuración y límites. Gateproxy solo aporta los valores de red y consume los resultados.

#### Proxy

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     During installation, the Squid port configuration asks for both ports. Defaults: proxy <code>3128</code>, intercept <code>3129</code>. Gateproxy applies the selected ports to its configuration files and passes both values to Proxymon. Proxymon writes them as <code>SQUID_MGR_PORT</code> and <code>SQUID_INTERCEPT_PORT</code> in <code>proxymon.env</code>, without asking again.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Durante la instalación, la configuración de puertos Squid pregunta ambos valores. Valores iniciales: proxy <code>3128</code>, transparente <code>3129</code>. Gateproxy aplica los puertos elegidos a sus archivos y pasa ambos valores a Proxymon. Proxymon los escribe como <code>SQUID_MGR_PORT</code> y <code>SQUID_INTERCEPT_PORT</code> en <code>proxymon.env</code>, sin volver a preguntar.
    </td>
  </tr>
</table>

##### Squid Port Validation

| Check | Description | Descripción |
|---|---|---|
| Reserved service ports | Both Squid ports reject `53`, `67`, `68`, `80`, `443`, `3092`, `18770`, `18771` and `18800`. GateProxy reserves these numbers for DNS, DHCP, Apache, SMBStack, Proxymon and WPAD. | Ambos puertos de Squid rechazan `53`, `67`, `68`, `80`, `443`, `3092`, `18770`, `18771` y `18800`. GateProxy reserva estos números para DNS, DHCP, Apache, SMBStack, Proxymon y WPAD. |
| Intercept port | `3129` is reserved for Squid interception. It is accepted in the intercept field and rejected in the explicit proxy field. Both selected ports must be distinct integers between 1 and 65535. | `3129` está reservado para la interceptación de Squid. Se acepta en el campo de interceptación y se rechaza en el campo del proxy explícito. Ambos puertos deben ser enteros distintos entre 1 y 65535. |
| Existing listeners | During port entry, a reserved or occupied TCP port prompts another attempt. Before applying the selected ports, the installer checks both again, including defaults. An occupied port or failed socket query aborts before port substitution. | Durante la selección, un puerto reservado u ocupado por TCP provoca otro intento. Antes de aplicar los puertos elegidos, el instalador comprueba ambos nuevamente, incluidos los predeterminados. Un puerto ocupado o una consulta de sockets fallida detiene la instalación antes de sustituir puertos. |

##### Proxy and PAC Ports

| Component | Port | Description | Descripción |
| :--- | :---: | :--- | :--- |
| Squid (squid-openssl) | `3128` | Explicit proxy with rock/ufs cache | Proxy explícito con caché rock/ufs |
| Squid (squid-openssl) | `3129` | Intercept port for captive-portal probes and clients not using the PAC, filtered by the same ACLs | Puerto transparente para sondeos de portal cautivo y clientes sin PAC, filtrados por las mismas ACL |
| WPAD/PAC (Apache2) | `18800` | Proxy auto-config served via `wpad.pac` | Autoconfiguración de proxy servida por `wpad.pac` |
| Proxymon | `18770` | Bandwidth monitoring dashboard | Panel de monitoreo de ancho de banda |
| Proxymon | `18771` | Bandwidth quota warning page (bandata redirect) | Página de aviso de cuota (redirección de bandata) |

#### Web / Admin

| Component | Port | Description | Descripción |
| :--- | :---: | :--- | :--- |
| Apache2 | `80` | Web server with PHP support and administration pages; WPAD uses its own listener on port 18800 | Servidor web con PHP y páginas de administración; WPAD utiliza su propia escucha en el puerto 18800 |
| Webmin | `10000` | Server administration panel (`https://localhost:10000`) | Panel de administración del servidor (`https://localhost:10000`) |
| Webmin: Text Editor | `10000` | Edit ACL files from the browser | Editar archivos ACL desde el navegador |
| Webmin: Service Monitor (`servicemon`) | `10000` | Watch and restart services | Monitorear y reiniciar servicios |
| Webmin: Netplan Manager (`netplanmgr`) | `10000` | Manage network configuration | Gestionar configuración de red |

#### DHCP

| Component | Config | Description | Descripción |
| :--- | :--- | :--- | :--- |
| pydhcp | `/etc/pydhcp/core/pydhcpd.conf` | Python-based DHCP server; default pool range 220–235 | Servidor DHCP en Python; rango de pool inicial 220–235 |

> Pool range and other DHCP settings can be changed in `/etc/pydhcp/pydhcp.env` after installation.
>
> El rango del pool y otros parámetros DHCP pueden modificarse en `/etc/pydhcp/pydhcp.env` luego de la instalación.

#### DNS

| Component | Config | Description | Descripción |
| :--- | :--- | :--- | :--- |
| DNS via pydhcp | `/etc/pydhcp` | pydhcp owns Unbound installation, configuration, conflict checks, name publication and DNS backups. GateProxy checks DNS conflicts at startup, checks port 53 again on the chosen server IP and passes upstream choices; it does not install or configure Unbound directly | pydhcp administra instalación, configuración, conflictos, publicación de nombres y respaldos DNS. GateProxy comprueba conflictos DNS al inicio, vuelve a comprobar el puerto 53 en la IP elegida del servidor y transmite los DNS externos elegidos; no instala ni configura Unbound directamente |

#### Security / Monitoring

| Component | Port | Description | Descripción |
| :--- | :---: | :--- | :--- |
| Suricata IDS | — | Intrusion detection in AF-PACKET mode with auto-update rules; community-id enabled | Detección de intrusiones en modo AF-PACKET con reglas autoactualizadas; community-id activo |
| suridata | — | Turns `drop.conf` matches into blocks through the `suridata` ipset; cron every 5 minutes | Convierte las coincidencias de `drop.conf` en bloqueos mediante el ipset `suridata`; cron cada 5 minutos |
| EveBox | `5636` | Suricata event browser (`http://localhost:5636`) | Visor de eventos de Suricata (`http://localhost:5636`) |
| fail2ban | — | Brute-force protection with custom jail config and optional ntfy alerts | Protección contra fuerza bruta con jaulas propias y avisos ntfy opcionales |
| ttyd | `7681` | Web terminal, loopback only (`http://localhost:7681`) | Terminal web, solo en loopback (`http://localhost:7681`) |

##### Fail2ban Rules

| Rule | Port | Failures | Blocks | Bloquea |
| :--- | :---: | :---: | :--- | :--- |
| `sshd` | `22` | 3 | Failed SSH logins | Accesos SSH fallidos |
| `pam-generic` | all / todos | 3 | Failed system logins | Accesos fallidos al sistema |
| `webmin-auth` | `10000` | 3 | Failed Webmin logins | Accesos fallidos a Webmin |
| `apache-auth` | `80`, `443` | 3 | Failed Apache logins | Accesos fallidos a Apache |
| `apache-noscript` | `80`, `443` | 3 | Searches for scripts that do not exist | Búsqueda de scripts que no existen |
| `apache-overflows` | `80`, `443` | 2 | Malformed or oversized requests | Peticiones malformadas o demasiado largas |
| `apache-nohome` | `80`, `443` | 2 | Searches for user home directories | Búsqueda de carpetas de usuarios |
| `apache-botsearch` | `80`, `443` | 2 | Searches for known vulnerable applications | Búsqueda de aplicaciones vulnerables conocidas |
| `apache-badbots` | `80`, `443` | 1 | Known malicious bots | Bots maliciosos conocidos |
| `apache-fakegooglebot` | `80`, `443` | 1 | Bots that pretend to be Googlebot | Bots que se hacen pasar por Googlebot |
| `apache-shellshock` | `80`, `443` | 1 | Shellshock attacks | Ataques Shellshock |

> An IP that reaches the number of failures within 10 minutes is blocked for 24 hours. The `squid` and `apache-modsecurity` rules are included but disabled.
>
> Una IP que alcanza el número de fallos en 10 minutos queda bloqueada 24 horas. Las reglas `squid` y `apache-modsecurity` se incluyen desactivadas.

###### Unblock an IP

```bash
# List the blocked IPs / Listar las IP bloqueadas
sudo fail2ban-client banned
# Unblock one IP in every rule / Desbloquear una IP en todas las reglas
sudo fail2ban-client unban 203.0.113.5
```

###### False Positives

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      If Fail2ban blocks a legitimate IP, unblock it and add it to the allowlist, so that it is not blocked again. The allowlist is the <code>ignoreip</code> key, in the <code>[DEFAULT]</code> section of <code>/etc/fail2ban/jail.local</code>. By default it contains the local address and the server IP: the installer replaces <code>192.168.0.10</code> with the IP you chose. Add yours at the end; it accepts IPs and networks separated by spaces. There is no need to stop Fail2ban.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Si Fail2ban bloquea una IP legítima, desbloquéala y agrégala a la lista blanca, para que no se vuelva a bloquear. La lista blanca es la clave <code>ignoreip</code>, en la sección <code>[DEFAULT]</code> de <code>/etc/fail2ban/jail.local</code>. Por defecto contiene la dirección local y la IP del servidor: el instalador reemplaza <code>192.168.0.10</code> por la IP que elegiste. Agrega las tuyas al final; acepta IP y redes separadas por espacios. No hace falta detener Fail2ban.
    </td>
  </tr>
</table>

```ini
[DEFAULT]
# Add one IP / Agregar una IP
ignoreip = 127.0.0.1/8 192.168.0.10 192.168.0.25
# Or a whole subnet: none of its devices will be blocked
# O una subred completa: no se bloqueará ninguno de sus equipos
#ignoreip = 127.0.0.1/8 192.168.0.10 192.168.0.0/24
```

```bash
# Apply the change / Aplicar el cambio
sudo fail2ban-client reload
```

#### Net Tools

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Command-line tools for the administrator. No script of the stack invokes them.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Herramientas de línea de comandos para el administrador. Ningún script del stack las invoca.
    </td>
  </tr>
</table>

| Tool | Purpose | Propósito |
| :--- | :--- | :--- |
| `iw` | Wireless interfaces (`iw dev`) | Interfaces inalámbricas (`iw dev`) |
| `fping`, `ethtool` | Host reachability and NIC settings | Alcance de hosts y ajustes de la tarjeta de red |
| `iperf3` | Throughput test (server: `iperf3 -s`, client: `iperf3 -c SERVER_IP`) | Prueba de rendimiento (servidor: `iperf3 -s`, cliente: `iperf3 -c SERVER_IP`) |
| `masscan`, `nmap`, `python3-nmap`, `ndiff` | Port scanning and scan comparison | Escaneo de puertos y comparación de escaneos |
| `nbtscan`, `nast`, `arp-scan`, `arping`, `netdiscover` | LAN discovery over NetBIOS and ARP | Descubrimiento de la LAN por NetBIOS y ARP |
| `traceroute`, `mtr-tiny` | Path tracing to a domain or IP | Trazado de ruta hacia un dominio o IP |

#### Backup

| Component | Description | Descripción |
| :--- | :--- | :--- |
| Timeshift | System snapshots | Instantáneas del sistema |
| FreeFileSync | File mirror sync, updated weekly by `/etc/scr/ffsupdate.sh` | Sincronización espejo de archivos, actualizada cada semana por `/etc/scr/ffsupdate.sh` |
| `bkconf.sh` | Creates a configuration ZIP in `BACKUP_DIR` and retains three archives. Manual; `--install` registers its monthly task and `--uninstall` removes it | Crea un ZIP de configuración en `BACKUP_DIR` y conserva tres respaldos. Manual; `--install` registra su tarea mensual y `--uninstall` la elimina |

##### Manual Recovery

| Description | Descripción |
|---|---|
| **No automatic restore**. `bkconf.sh` saves the configuration of the whole server and has no `--restore`. Recover only the files you need, one by one. | **Sin restauración automática**. `bkconf.sh` guarda la configuración de todo el servidor y no tiene `--restore`. Recupere solo los archivos que necesite, uno por uno. |
| **Do not extract a whole backup over `/`**. It would replace `/etc/fstab`, `/etc/netplan` and all of `/var/www` with those of that date. The server might not start, might lose its network, or might lose current data. | **No extraiga una copia completa sobre `/`**. Reemplazaría `/etc/fstab`, `/etc/netplan` y todo `/var/www` por los de esa fecha. El servidor podría no arrancar, quedar sin red o perder datos actuales. |
| **Other projects**. PyDHCP, UHM, SMBStack, Proxymon and Suridata have their own backup script with `--restore`. | **Otros proyectos**. PyDHCP, UHM, SMBStack, Proxymon y Suridata tienen su propio script de respaldo con `--restore`. |

Example with `squid.conf` / Ejemplo con `squid.conf`:

```bash
# List the backups / Listar las copias
sudo ls /etc/bak/gateproxy
# Extract one file to a separate folder / Extraer un archivo a una carpeta aparte
sudo unzip -K -X /etc/bak/gateproxy/bkconf_YYYYMMDD_HHMMSS.zip etc/squid/squid.conf -d /root/recovery
# Compare it with the current one / Compararlo con el actual
sudo diff /root/recovery/etc/squid/squid.conf /etc/squid/squid.conf
# Keep the current one and replace it / Guardar el actual y reemplazarlo
sudo cp -a /etc/squid/squid.conf /etc/squid/squid.conf.bak
sudo cp -a /root/recovery/etc/squid/squid.conf /etc/squid/squid.conf
# Check it and reload Squid / Comprobarlo y recargar Squid
sudo squid -k parse && sudo systemctl reload squid
# Remove the folder / Eliminar la carpeta
sudo rm -r /root/recovery
```

#### ACL Structure

| Function | Description | Descripción |
| :--- | :--- | :--- |
| ACL deployment | Squid lists live in <code>/etc/squid/acl/</code>. Administrator lists live in <code>/etc/acl/</code>. Squid templates are copied only when missing. Missing MAC files are created empty. Webmin Text Editor lists the MAC files. | Las listas de Squid están en <code>/etc/squid/acl/</code>. Las del administrador están en <code>/etc/acl/</code>. Las plantillas de Squid solo se copian si faltan. Los archivos MAC que faltan se crean vacíos. Text Editor de Webmin lista los archivos MAC. |
| MAC entry format | MAC list files use pydhcp's own entry format: <code>a;MAC;IP;HOSTNAME;</code>. The leading <code>a</code> marks an active entry — <code>iptables.sh</code> only reads lines starting with <code>a;</code> and a non-empty MAC field; anything else (including a different leading character or a commented-out <code>#a;...</code> line) is ignored. | Los archivos de listas MAC usan el mismo formato de entrada que pydhcp: <code>a;MAC;IP;HOSTNAME;</code>. La <code>a</code> inicial marca una entrada activa — <code>iptables.sh</code> sólo lee líneas que empiecen con <code>a;</code> y tengan el campo MAC no vacío; cualquier otra cosa (incluido un carácter inicial distinto o una línea comentada <code>#a;...</code>) se ignora. |

```
/etc/acl/
├── mac-limited.txt
├── mac-unlimited.txt
└── blockports.txt    # only when the BLOCKPORTS rule is enabled

/etc/squid/acl/
├── aipextra.txt
├── allowdomains.txt
├── allowip.txt       # downloaded from BlackIP
├── blackweb.txt      # downloaded from BlackWeb
├── blockdomains.txt
├── blockext.txt
├── blockmime.txt
├── blockpatterns.txt
├── blocktlds.txt     # downloaded from BlackWeb
├── blockua.txt       # downloaded from BlackWeb
├── rwext.txt         # downloaded from BlackWeb
├── web3domains.txt   # downloaded from BlackWeb
└── web3tld.txt       # downloaded from BlackWeb
```

> Suricata's blocklist (`blocksuri.txt`) is not under `/etc/acl/`: it lives in `/etc/suricata/acl/blocksuri.txt`, generated by `suridata.sh`. MACs blocked from a DHCP lease (`blockdhcp.txt`) belong to pydhcp and live at `/etc/pydhcp/acl/blockdhcp.txt`.
>
> La lista de bloqueo de Suricata (`blocksuri.txt`) no está en `/etc/acl/`: vive en `/etc/suricata/acl/blocksuri.txt`, generada por `suridata.sh`. Las MAC bloqueadas por concesión DHCP (`blockdhcp.txt`) pertenecen a pydhcp y viven en `/etc/pydhcp/acl/blockdhcp.txt`.

#### Firewall

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     The firewall (<code>iptables.sh</code>) uses an O(1) ipset-based architecture. Every LAN device is identified by MAC+IP binding derived from the DHCP server config. Global IPv4 policy is permissive with explicit drops; IPv6 is closed by default on LAN. It has no switches and no UniFi rules. Direct HTTPS and QUIC (443) are always dropped, so HTTPS goes only through Squid.
    </td>
    <td style="width: 50%; vertical-align: top;">
     El firewall (<code>iptables.sh</code>) usa una arquitectura basada en ipset O(1). Cada dispositivo LAN es identificado por enlace MAC+IP derivado de la configuración del servidor DHCP. La política IPv4 global es permisiva con drops explícitos; IPv6 está cerrado por defecto en LAN. No tiene interruptores ni reglas UniFi. El HTTPS y QUIC directos (443) se descartan siempre, así que el HTTPS solo pasa por Squid.
    </td>
  </tr>
</table>

| Component | Config | Description | Descripción |
| :--- | :--- | :--- | :--- |
| iptables + ipset | `/etc/scr/iptables.sh` | Stateful firewall with MAC-based access control | Firewall con estado y control de acceso por MAC |
| ulogd2 | `/var/log/ulog/syslogemu.log` | Kernel-level packet logging via NFLOG | Registro de paquetes a nivel de kernel mediante NFLOG |

##### ipsets

| ipset | Type | Description | Descripción |
| :--- | :--- | :--- | :--- |
| `macunlimited` | `hash:mac` | Full bypass for APs, managed switches and similar infrastructure. It also **requires a matching static reservation in `pydhcpd.conf`**, because `MACCHECK` checks `macip`, not this list | Acceso total para APs, switches administrables e infraestructura similar. Además **exige una reserva estática en `pydhcpd.conf`**, porque `MACCHECK` consulta `macip`, no esta lista |
| `maclimited` | `hash:mac` | Routed through Squid: explicit via PAC (port 3128, served on 18800), or intercepted (port 3129) for HTTP without PAC. Same reservation requirement as `macunlimited` | Enrutados por Squid: explícito por PAC (puerto 3128, servido en 18800), o transparente (puerto 3129) para HTTP sin PAC. Misma exigencia de reserva que `macunlimited` |
| `macports` | `list:set` | Groups other MAC sets for shared service rules. Its current member is `maclimited`. The same static-reservation requirement applies. | Agrupa otros conjuntos de MAC para compartir reglas de servicios. Su miembro actual es `maclimited`. Se aplica el mismo requisito de reserva estática. |
| `macip` | `hash:ip,mac` | <ul><li>MAC and IP binding, built from the static <code>host {}</code> blocks in <code>pydhcpd.conf</code>, not directly from <code>mac-*.txt</code>.</li><li>Adding a MAC to <code>mac-unlimited.txt</code> or <code>mac-limited.txt</code> classifies it but does <strong>not</strong> grant network access by itself.</li><li>A device without a matching static reservation is dropped by <code>MACCHECK</code> before the other lists are evaluated.</li><li>pydhcp provides <code>tools/pyleases.sh</code> to generate those reservations from the same <code>mac-*.txt</code> files.</li><li>Run it after editing any of them, or add the reservation by hand; no installer schedules it.</li></ul> | <ul><li>Enlace MAC e IP, construido desde los bloques estáticos <code>host {}</code> de <code>pydhcpd.conf</code>, no directamente desde <code>mac-*.txt</code>.</li><li>Agregar una MAC a <code>mac-unlimited.txt</code> o <code>mac-limited.txt</code> la clasifica, pero <strong>no</strong> concede acceso a la red por sí solo.</li><li>Un dispositivo sin reserva estática coincidente se descarta mediante <code>MACCHECK</code> antes de evaluar las demás listas.</li><li>pydhcp proporciona <code>tools/pyleases.sh</code> para generar esas reservas desde los mismos archivos <code>mac-*.txt</code>.</li><li>Ejecútalo después de editar cualquiera de ellos, o agrega la reserva a mano; ningún instalador lo programa.</li></ul> |
| `blockports` | `bitmap:port` | Blocked port numbers (VPN tunnels, P2P, cryptomining, legacy protocols) | Números de puertos bloqueados (túneles VPN, P2P, criptominería, protocolos obsoletos) |
| `suridata` | `hash:ip` | Remote IPs flagged by Suricata alerts matching a `drop.conf` signature; silent `DROP` | IP remotas marcadas por alertas de Suricata que coinciden con `drop.conf`; `DROP` silencioso |
| `bandata` | `hash:ip` | IPs over bandwidth quota, left with DNS and port 80 only and redirected to a warning page. Proxymon creates and fills it, not `iptables.sh`, which only opens port 18771 for the warning page | IP que superaron la cuota, con solo DNS y puerto 80, redirigidas a una página de aviso. La crea y llena Proxymon, no `iptables.sh`, que solo abre el puerto 18771 para esa página |

##### Blocked Ports (`blockports.txt`)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     <code>blockports.txt</code> holds the ports to block outbound from the LAN, one per line. They cover VPNs and tunnels, P2P, cryptomining, Tor, alternate proxies and legacy or risky protocols. The list is the ACL itself, so consult the file for the current entries. The rule is optional and commented out by default in <code>iptables.sh</code>. Once enabled, it downloads the list from <code>vault/acl</code> when it is missing or empty. If the download fails, it logs a <code>WARNING ... -alert</code>, skips the port rule and continues. Port 443 is never taken from the list.
    </td>
    <td style="width: 50%; vertical-align: top;">
     <code>blockports.txt</code> contiene los puertos que se bloquean en tráfico saliente desde la LAN, uno por línea. Cubren VPN y túneles, P2P, criptominería, Tor, proxies alternativos y protocolos antiguos o riesgosos. La lista es la ACL misma, así que las entradas vigentes se consultan en el archivo. La regla es opcional y viene comentada por defecto en <code>iptables.sh</code>. Una vez activada, descarga la lista desde <code>vault/acl</code> cuando falta o está vacía. Si la descarga falla, registra un <code>WARNING ... -alert</code>, omite la regla de puertos y continúa. El puerto 443 nunca se toma de la lista.
    </td>
  </tr>
</table>

##### Suricata-driven IP Blocking (`suridata`)

| Function | Description | Descripción |
| :--- | :--- | :--- |
| Alert processing | Suricata records alerts in IDS mode. Every five minutes, `suridata.sh` processes alerts whose SIDs have a `drop` action in the generated rules. It adds the remote IP of each alert, source or destination, to `blocksuri.txt`, except for DNS alerts other than `ET DROP` and `ET TOR`, updates the `suridata` ipset and inserts its own NFLOG and DROP rules at the start of mangle PREROUTING. These rules apply to the LAN interface without a MAC-group exemption. After `iptables.sh` clears the tables, the next `suridata.sh` run reinstalls them. | Suricata registra alertas en modo IDS. Cada cinco minutos, `suridata.sh` procesa las alertas cuyas SID tienen acción `drop` en las reglas generadas. Añade la IP remota de cada alerta, origen o destino, a `blocksuri.txt`, salvo en las alertas DNS que no sean `ET DROP` ni `ET TOR`, actualiza el ipset `suridata` e inserta sus propias reglas NFLOG y DROP al inicio de mangle PREROUTING. Estas reglas se aplican a la interfaz LAN sin una excepción por grupo MAC. Después de que `iptables.sh` vacía las tablas, la siguiente ejecución de `suridata.sh` las reinstala. |
| Rule updates | <ul><li><b>Editing <code>drop.conf</code> / <code>disable.conf</code>:</b> <code>suricataupdate.sh</code> is the only script that reads these files and applies them to <code>suricata.rules</code>; it only runs once a day via cron (2 AM).</li><li>A SID you just added to <code>drop.conf</code> stays as plain <code>alert</code> (not blocked) until that cron runs.</li><li>To apply the change immediately, run both in order: <code>sudo bash /etc/suricata/suricataupdate.sh && sudo bash /etc/suricata/suridata.sh</code> — on that first <code>suridata.sh</code> run after the SID becomes <code>drop</code>, it also does a one-time full <code>eve.json</code> rescan for that SID (tracked via <code>suridata.sids</code>), so alerts that already fired earlier that day get backfilled into <code>blocksuri.txt</code> too, not just alerts from that point forward.</li></ul> | <ul><li><b>Al editar <code>drop.conf</code> / <code>disable.conf</code>:</b> <code>suricataupdate.sh</code> es el único script que lee estos archivos y los aplica a <code>suricata.rules</code>; corre una sola vez al día por cron (2 AM).</li><li>Una SID recién agregada a <code>drop.conf</code> queda como <code>alert</code> plano (sin bloquear) hasta que corra ese cron.</li><li>Para aplicar el cambio de inmediato, corre ambos en orden: <code>sudo bash /etc/suricata/suricataupdate.sh && sudo bash /etc/suricata/suridata.sh</code> — en esa primera corrida de <code>suridata.sh</code> después de que la SID pasa a <code>drop</code>, también hace un escaneo completo único de <code>eve.json</code> para esa SID (rastreado vía <code>suridata.sids</code>), así que las alertas que ya habían ocurrido ese mismo día también quedan agregadas a <code>blocksuri.txt</code>, no solo las de ahí en adelante.</li></ul> |
| Live blocking | Between reloads, <code>suridata.sh</code> also patches the live <code>suridata</code> ipset directly with any newly found IP, so a new block takes effect within one cron cycle instead of waiting for the next full firewall reload. | Entre recargas, <code>suridata.sh</code> también aplica directamente al ipset <code>suridata</code> en vivo cualquier IP recién encontrada, para que un nuevo bloqueo surta efecto en el mismo ciclo de cron, sin esperar la siguiente recarga completa del firewall. |
| Log cleanup | <b>Log cleanup:</b> <code>suricataclean.sh</code> runs monthly via cron and truncates Suricata's own logs. It is the third and last cron entry of the Suricata component, alongside <code>suricataupdate.sh</code> (daily, 2 AM) and <code>suridata.sh</code> (every 5 minutes). | <b>Limpieza de logs:</b> <code>suricataclean.sh</code> corre por cron una vez al mes y trunca los logs propios de Suricata. Es la tercera y última entrada de cron del componente Suricata, junto a <code>suricataupdate.sh</code> (diaria, 2 AM) y <code>suridata.sh</code> (cada 5 minutos). |
| Local exclusion | <ul><li><b>Local exclusion:</b> Suridata reads <code>SERV_SUBNET</code>, <code>SERV_MASK</code> and <code>WAN_IFACE</code> from <code>/etc/suricata/data/suridata.env</code>.</li><li>It excludes the complete configured LAN network and current WAN IPv4 networks, using their actual masks.</li><li>No <code>/24</code> is assumed.</li><li>It also excludes the IPs the administrator adds to <code>/etc/suricata/acl/allowsuri.txt</code> and, only if the file exists, those in <code>/etc/suricata/acl/dns.txt</code>.</li><li>Matching addresses already present are removed from the blocklist and live ipset.</li><li>Missing or invalid required network settings abort execution.</li><li>Suridata validates LAN/WAN IPv4 before installing its packages.</li><li>If runtime WAN IPv4 detection fails, it aborts before changing blocks; existing blocks remain unchanged.</li></ul> | <ul><li><b>Exclusión local:</b> Suridata lee <code>SERV_SUBNET</code>, <code>SERV_MASK</code> y <code>WAN_IFACE</code> desde <code>/etc/suricata/data/suridata.env</code>.</li><li>Excluye la red LAN completa y las redes IPv4 WAN actuales mediante sus máscaras reales.</li><li>No asume <code>/24</code>.</li><li>También excluye las IP que el administrador agrega en <code>/etc/suricata/acl/allowsuri.txt</code> y, solo si el archivo existe, las de <code>/etc/suricata/acl/dns.txt</code>.</li><li>Retira direcciones coincidentes de la lista y del ipset activo.</li><li>Aborta si faltan ajustes de red requeridos o son inválidos.</li><li>Suridata valida IPv4 LAN/WAN antes de instalar sus paquetes.</li><li>Si falla detectar IPv4 WAN durante la ejecución, aborta antes de modificar bloqueos; conserva los existentes.</li></ul> |

##### Security Rules

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>SYN flood protection via rate-limited <code>syn_flood</code> chain</li><li>TCP scan and malformed packet drops (SYN+FIN, SYN+RST, NEW with SYN+ACK)</li><li>Bittorrent, Tor and other protocol-level detection is handled by Suricata, not by hex-string matching in <code>iptables.sh</code></li><li>GRE (protocol 47) and 6to4 (protocol 41) blocked from LAN</li><li>Windows ICS network range (<code>192.168.137.0/24</code>) blocked</li><li>NetBIOS NMBD (137–139), CoAP (5683–5684), mDNS noise and WUDO WAN traffic blocked</li><li>Bogon and reserved-range filtering (RFC1918, link-local, test-nets) is available in <code>iptables.sh</code> but <strong>disabled by default</strong>. Enabling it blindly can lock the LAN out of its own network when the server's subnet falls inside a blocked RFC1918 range. Read the comment above the <code>BOGONS</code> block first.</li></ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>Protección contra SYN flood mediante la cadena <code>syn_flood</code> con límite de tasa</li><li>Descarte de escaneos TCP y paquetes mal formados (SYN+FIN, SYN+RST, NEW con SYN+ACK)</li><li>La detección de Bittorrent, Tor y otros protocolos la hace Suricata, no la coincidencia hexadecimal en <code>iptables.sh</code></li><li>GRE (protocolo 47) y 6to4 (protocolo 41) bloqueados desde la LAN</li><li>Rango de red de Windows ICS (<code>192.168.137.0/24</code>) bloqueado</li><li>NetBIOS NMBD (137–139), CoAP (5683–5684), ruido mDNS y tráfico WUDO hacia WAN bloqueados</li><li>El filtrado de bogones y rangos reservados (RFC1918, link-local, test-nets) existe en <code>iptables.sh</code> pero está <strong>desactivado por defecto</strong>. Activarlo a ciegas puede dejar la LAN fuera de su propia red si la subred del servidor cae en un rango RFC1918 bloqueado. Lee antes el comentario sobre el bloque <code>BOGONS</code>.</li></ul>
    </td>
  </tr>
</table>

##### Allowed LAN Services (`macports`)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Devices registered in <code>macports</code> have access to the services below. DNS (UDP/TCP 53) to <code>SERVER_IP</code> is one of them, with a limit of 15 new UDP queries per second per device; DNS to any other server is logged as <code>DNS-DROP:</code> and dropped. <code>macunlimited</code> devices have no DNS restriction.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Los dispositivos registrados en <code>macports</code> tienen acceso a los servicios de abajo. El DNS (UDP/TCP 53) hacia <code>SERVER_IP</code> es uno de ellos, con un límite de 15 consultas UDP nuevas por segundo y dispositivo; el DNS hacia cualquier otro servidor se registra como <code>DNS-DROP:</code> y se descarta. Los dispositivos de <code>macunlimited</code> no tienen restricción de DNS.
    </td>
  </tr>
</table>

<table width="100%">
  <tr><th>Service / Servicio</th><th>Ports / Puertos</th></tr>
  <tr><td>Printing / Impresión</td><td>IPP 631, JetDirect/RAW 9100, SNMP 161–162, prnrequest/prnstatus 3910–3911, Epson ENPC UDP 3289</td></tr>
  <tr><td>Email / Correo</td><td>SMTP 465, 587; IMAP 993; POP3 995; STARTTLS 143, 110</td></tr>
  <tr><td>Messaging / XMPP / Mensajería / XMPP</td><td>5222, 5223, 5228, 5269</td></tr>
  <tr><td>WebRTC / STUN-TURN / WebRTC / STUN-TURN</td><td>UDP 3478–3481, 19302–19309; TCP 3478, 5349</td></tr>
  <tr><td>Samba / SMB / Samba / SMB</td><td>TCP 445; the SMBStack panel on 3092 listens on loopback only / TCP 445; el panel SMBStack en 3092 escucha solo en loopback</td></tr>
  <tr><td>LAN discovery / Descubrimiento LAN</td><td>mDNS 5353, LLMNR 5355, SSDP/UPnP 1900 and UDP 5000, WSD 3702 and TCP 5357–5358, IGMP</td></tr>
  <tr><td>Multimedia and streaming / Multimedia y streaming</td><td>TCP 2869, 8200</td></tr>
  <tr><td>NTP / NTP</td><td>UDP 123</td></tr>
  <tr><td>KMS / KMS</td><td>Windows activation 1688</td></tr>
</table>

### Optional Packages

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     The installer offers three optional installation prompts at the end of the base setup.
    </td>
    <td style="width: 50%; vertical-align: top;">
     El instalador ofrece tres prompts de instalación opcionales al final de la configuración base.
    </td>
  </tr>
</table>

#### Optional GTK Pack

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Desktop applications. Only useful on a machine with a graphical session.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Aplicaciones de escritorio. Solo útiles en una máquina con sesión gráfica.
    </td>
  </tr>
</table>

| Package | Description | Descripción |
| :--- | :--- | :--- |
| `gparted` | Partition editor | Editor de particiones |
| `gnome-disk-utility` | GNOME disk manager | Gestor de discos de GNOME |
| `qdirstat` | Disk usage analyzer | Analizador de uso de disco |
| `baobab` | Disk usage analyzer (GNOME) | Analizador de uso de disco (GNOME) |
| `gsmartcontrol` | GUI for SMART disk health | Interfaz gráfica para la salud SMART |
| `cpu-x` | Hardware information viewer | Visor de información de hardware |
| `synaptic` | Graphical package manager | Gestor gráfico de paquetes |
| `gdebi` | Graphical `.deb` installer | Instalador gráfico de `.deb` |
| `gtkhash` | Checksum calculator | Calculadora de sumas de verificación |
| `wmctrl` | Window manager control | Control del gestor de ventanas |
| `mesa-utils` | OpenGL diagnostics (`glxinfo`, `glxgears`) | Diagnóstico de OpenGL (`glxinfo`, `glxgears`) |
| `fsearch` | Fast file search; adds an external PPA | Búsqueda rápida de archivos; agrega un PPA externo |
| `lynis` | Security auditing (`lynis -c -Q`; log at `/var/log/lynis.log`) | Auditoría de seguridad (`lynis -c -Q`; log en `/var/log/lynis.log`) |

#### Optional Pack: Samba

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Installs <b>smbstack</b> — a Samba server with a shared folder, Recycle Bin, and audit logging configured out of the box. <code>smbstack</code> manages its own veto list for common unwanted file types (<code>/etc/smbstack/acl/commonveto.txt</code>, active by default) — not gateproxy's responsibility.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Instala <b>smbstack</b> — un servidor Samba con carpeta compartida, Papelera de Reciclaje y registro de auditoría configurados de fábrica. <code>smbstack</code> gestiona su propia lista veto de tipos de archivo comunes no deseados (<code>/etc/smbstack/acl/commonveto.txt</code>, activa por defecto) — no es responsabilidad de gateproxy.
    </td>
  </tr>
</table>

#### Optional Pack: UHM

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>This prompt only appears if a local UniFi Network controller is detected first — classic (<code>dpkg</code> package <code>unifi</code>) or unifi-os (<code>/var/lib/uosserver/server.conf</code>, podman-based).</li><li>If neither is found, the prompt is skipped entirely — gateproxy does not install UniFi or podman itself.</li><li>To install UniFi Network self-hosted / UniFi OS Server first, use <a href="https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/unifisetup.sh"><code>unifisetup.sh</code></a>, then run <code>uhmsetup.sh</code> from the <a href="https://github.com/maravento/uhm">uhm</a> repository.</li><li>Installs <b>UniFi Host Manager (UHM)</b>, which requires pydhcp already installed and running — a requirement gateproxy's own base setup already satisfies. <code>uhm</code> runs its own interactive installer (<code>uhmsetup.sh</code>): it reads pydhcp's network values from <code>pydhcp.env</code> automatically, then prompts for its own UniFi-specific settings (controller credentials, SSID, etc.) directly.</li></ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul><li>Este prompt sólo aparece si primero se detecta un controlador UniFi Network local — classic (paquete <code>dpkg</code> <code>unifi</code>) o unifi-os (<code>/var/lib/uosserver/server.conf</code>, basado en podman).</li><li>Si no se detecta ninguno, el prompt se omite por completo — gateproxy no instala UniFi ni podman por sí mismo.</li><li>Para instalar primero UniFi Network self-hosted / UniFi OS Server, use <a href="https://raw.githubusercontent.com/maravento/vault/refs/heads/master/scripts/bash/unifisetup.sh"><code>unifisetup.sh</code></a>, y luego ejecute <code>uhmsetup.sh</code> desde el repositorio de <a href="https://github.com/maravento/uhm">uhm</a>.</li><li>Instala <b>UniFi Host Manager (UHM)</b>, que requiere tener pydhcp ya instalado y corriendo — requisito que la configuración base de gateproxy ya satisface. <code>uhm</code> ejecuta su propio instalador interactivo (<code>uhmsetup.sh</code>): lee automáticamente los valores de red de pydhcp desde <code>pydhcp.env</code>, y luego pregunta directamente por sus propios parámetros específicos de UniFi (credenciales del controlador, SSID, etc.).</li></ul>
    </td>
  </tr>
</table>

### Post-Install

#### Scripts (`/etc/scr/`)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer copies project scripts from <code>scr/</code> to <code>/etc/scr/</code> and downloads the external scripts listed below.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador copia los scripts del proyecto desde <code>scr/</code> a <code>/etc/scr/</code> y descarga los scripts externos enumerados abajo.
    </td>
  </tr>
</table>

| Script | Source / Origen | Trigger | Description | Descripción |
| :--- | :--- | :--- | :--- | :--- |
| `iptables.sh` | `scr/` | manual | Load firewall rules and ipsets. Some deployed tools — <code>iptables.sh</code> here, and pydhcp's own <code>pyleases.sh</code> — are never added to cron automatically by any installer. Scheduling them (or not) is entirely up to the operator, based on their own needs. | Carga las reglas del firewall y los ipsets. Algunas herramientas desplegadas — <code>iptables.sh</code> aquí, y <code>pyleases.sh</code> de pydhcp — nunca se agregan al cron automáticamente por ningún instalador. Programarlas (o no) queda enteramente a criterio del operador, según sus necesidades. |
| `serverboot.sh` | `scr/` | manual (`alias server`) | Waits for network readiness, reloads DHCP and Squid, then restarts Apache, available Samba services and rsyslog. Reports failures | Espera que la red esté disponible, recarga DHCP y Squid, y reinicia Apache, los servicios Samba disponibles y rsyslog. Informa los fallos |
| `serviceswatch.sh` | PyDHCP, Proxymon, SMBStack, UHM | every minute | Restarts the services of those projects, including Apache, Squid, Unbound and rsyslog. It also restarts Fail2ban, Webmin, ttyd, Suricata and EveBox. It ignores missing or disabled services and waits ten minutes after a failed restart. Each of those installers deploys or replaces it, with its own file `/etc/cron.d/serviceswatch` | Levanta los servicios de esos proyectos, incluidos Apache, Squid, Unbound y rsyslog. También levanta Fail2ban, Webmin, ttyd, Suricata y EveBox. Ignora los servicios que no existen o están deshabilitados y espera diez minutos tras un reinicio fallido. Cada uno de esos instaladores lo despliega o lo reemplaza, con su propio archivo `/etc/cron.d/serviceswatch` |
| `killswitch.sh` | `scr/` | manual | Block all traffic in an emergency | Bloquea todo el tráfico en una emergencia |
| `bkconf.sh` | `scr/` | manual; monthly with `--install` | Creates a configuration ZIP in `BACKUP_DIR` and retains three archives. `--install` registers its monthly task; `--uninstall` removes that task | Crea un ZIP de configuración en `BACKUP_DIR` y conserva tres respaldos. `--install` registra su tarea mensual; `--uninstall` elimina esa tarea |
| `hwclock.sh` | external / externo | `@reboot` | Sync hardware clock | Sincroniza el reloj de hardware |
| `blackusb.sh` | external / externo | `@reboot` | USB device access control. The cron entry runs `blackusb.sh --off`, so the udev rule is moved aside on every boot and the control starts deactivated. Activate it with `blackusb.sh --on` | Control de acceso a dispositivos USB. La entrada de cron ejecuta `blackusb.sh --off`, así que la regla udev se aparta en cada arranque y el control queda desactivado. Actívalo con `blackusb.sh --on` |
| `cleaner.sh` | external / externo | `@weekly` | System cleanup | Limpieza del sistema |
| `ffsupdate.sh` | external / externo | `@weekly` | Update FreeFileSync | Actualiza FreeFileSync |
| `filereport.sh` | external / externo | manual | Generate file system report | Genera un informe del sistema de archivos |

### WPAD/PAC Integration

| Aspect | Description | Descripción |
|---|---|---|
| Deployment | GateProxy configures its interfaces before invoking PyDHCP. It passes `PYDHCP_LAN_IFACE` and `PYDHCP_SERVER_IP` and answers the WPAD/PAC prompt with `y`. PyDHCP deploys Apache’s WPAD VirtualHost and `/var/www/wpad/wpad.pac`. | GateProxy configura sus interfaces antes de invocar PyDHCP. Pasa `PYDHCP_LAN_IFACE` y `PYDHCP_SERVER_IP` y responde `y` a la pregunta sobre WPAD/PAC. PyDHCP despliega el VirtualHost WPAD de Apache y `/var/www/wpad/wpad.pac`. |
| PAC generation and proxy port | PyDHCP generates the PAC according to Squid’s availability at that moment. LAN destinations, local names and loopback use direct connections. Later, when GateProxy applies its Squid configuration, it replaces port `3128` in an existing `PROXY` entry with the selected proxy port. A PAC containing only `DIRECT` retains that content. | PyDHCP genera el PAC según la disponibilidad de Squid en ese momento. Los destinos LAN, nombres locales y loopback utilizan conexiones directas. Después, cuando GateProxy aplica su configuración de Squid, sustituye el puerto `3128` de una entrada `PROXY` existente por el puerto proxy seleccionado. Un PAC que contiene solamente `DIRECT` conserva ese contenido. |
| DHCP advertisement | PyDHCP enables WPAD after a complete PAC download with HTTP `200`. `pyleases.sh`, or `uhmleases.sh` when UHM manages DHCP reconstruction, repeats that check before generating option 252. | PyDHCP habilita WPAD tras descargar el PAC completo con HTTP `200`. `pyleases.sh`, o `uhmleases.sh` cuando UHM gestiona la reconstrucción DHCP, repite esa comprobación antes de generar la opción 252. |
| Firewall access | `iptables.sh` reads `WPAD_PORT` from `pydhcp.env`. It allows PAC access for `mac-limited` clients and blocks new connections from `mac-unlimited` clients to the proxy and PAC ports. | `iptables.sh` lee `WPAD_PORT` de `pydhcp.env`. Permite el acceso al PAC para clientes `mac-limited` y bloquea conexiones nuevas desde clientes `mac-unlimited` a los puertos del proxy y del PAC. |

### Manual Configuration Changes

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      During installation, <code>gpsetup.sh</code> replaces configuration placeholders with the selected values. Later changes are applied separately to each file. <code>iptables.sh</code> holds the Squid, Proxymon and SMBStack ports as variables in its <code>SERVICE PORTS</code> block; edit them by hand if a port changes later. Squid and the PAC use their own configuration files.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Durante la instalación, <code>gpsetup.sh</code> sustituye los marcadores de configuración por los valores seleccionados. Los cambios posteriores se aplican por separado a cada archivo. <code>iptables.sh</code> contiene los puertos de Squid, Proxymon y SMBStack como variables en su bloque <code>SERVICE PORTS</code>; edítelas a mano si un puerto cambia después. Squid y el PAC utilizan sus propios archivos de configuración.
    </td>
  </tr>
</table>

> **⚠️ WARNING -- Manual configuration changes:** Keep Squid, Proxymon, WPAD/PAC and firewall settings aligned after manual changes.
>
> **⚠️ WARNING -- Manual configuration changes:** Mantenga alineados Squid, Proxymon, WPAD/PAC y el firewall después de cambios manuales.

> **⚠️ WARNING -- Intended environment:** Gateproxy is a script designed for very specific network environments (see Requirements above for the supported OS/version). It is not intended for general or production use. Using it outside the environment for which it was designed may cause unexpected behavior or system misconfiguration. Use at your own risk.
>
> **⚠️ WARNING -- Intended environment:** Gateproxy es un script diseñado para entornos de red muy específicos (ver Requirements arriba para el SO/versión soportada). No está destinado para uso general ni en producción. Usarlo fuera del entorno para el que fue diseñado puede causar comportamientos inesperados o una mala configuración del sistema. Úselo bajo su propio riesgo.

## SCRIPT LOG DETAILS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>gpsetup.log</code> is written beside <code>gpsetup.sh</code> and cleared at the start of each run. <code>iptables.sh</code> and <code>killswitch.sh</code> share <code>/var/log/iptables.log</code>; <code>gpsetup.sh</code> configures its weekly rotation in <code>/etc/logrotate.d/iptables</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>gpsetup.log</code> se guarda junto a <code>gpsetup.sh</code> y se vacía al iniciar cada ejecución. <code>iptables.sh</code> y <code>killswitch.sh</code> comparten <code>/var/log/iptables.log</code>; <code>gpsetup.sh</code> configura su rotación semanal en <code>/etc/logrotate.d/iptables</code>.
    </td>
  </tr>
</table>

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
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Este repositorio</strong>
      <ul>
        <li>Puede incluir componentes de terceros.</li>
        <li>No acepta Pull Requests. Los cambios deben proponerse mediante Issues.</li>
        <li>Este proyecto no soporta retrocompatibilidad. Las nuevas versiones pueden requerir cambios de configuración o una reinstalación.</li>
      </ul>
    </td>
  </tr>
</table>

## DISCLAIMER

---

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
