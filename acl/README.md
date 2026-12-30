<!--
ACL lists documentation
FILE: acl/README.md
-->

# [ACL](https://github.com/maravento)

[![status-experimental](https://img.shields.io/badge/status-experimental-orange.svg)](https://github.com/maravento)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
     Shared firewall lists, for any project to download.
    </td>
    <td style="width: 50%; vertical-align: top;">
     Listas de firewall compartidas, para que cualquier proyecto las descargue.
    </td>
  </tr>
</table>

<!-- markdownlint-disable MD033 -->

## REQUIREMENTS

---

### Software

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The lists are plain text. <code>bogons.txt</code> and <code>blockports.txt</code> are loaded with <code>ipset</code> and applied with <code>iptables</code>. <code>dns.txt</code> is read by the scripts that use it.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Las listas son texto plano. <code>bogons.txt</code> y <code>blockports.txt</code> se cargan con <code>ipset</code> y se aplican con <code>iptables</code>. <code>dns.txt</code> la leen los scripts que la usan.
    </td>
  </tr>
</table>

## HOW TO USE

---

### Download

```bash
wget -qO bogons.txt https://raw.githubusercontent.com/maravento/vault/master/acl/bogons.txt
wget -qO blockports.txt https://raw.githubusercontent.com/maravento/vault/master/acl/blockports.txt
wget -qO dns.txt https://raw.githubusercontent.com/maravento/vault/master/acl/dns.txt
```

## HOW IT WORKS

---

### Lists

| List | Description | Descripción |
| --- | --- | --- |
| [bogons.txt](https://raw.githubusercontent.com/maravento/vault/master/acl/bogons.txt) | Reserved and unroutable IPv4 ranges, one per line. A line starting with `#` is ignored: a heading or a disabled range. Exception: BlackIP also applies the commented ranges. | Rangos IPv4 reservados y no enrutables, uno por línea. Una línea que empieza por `#` se ignora: es un título o un rango desactivado. Excepción: BlackIP también aplica los rangos comentados. |
| [blockports.txt](https://raw.githubusercontent.com/maravento/vault/master/acl/blockports.txt) | Ports to block, one per line. | Puertos que se bloquean, uno por línea. |
| [dns.txt](https://raw.githubusercontent.com/maravento/vault/master/acl/dns.txt) | Public DNS servers, one IPv4 per line. Projects use it so these servers are not blocked. A line starting with `#` is ignored. | Servidores DNS públicos, una IPv4 por línea. Los proyectos la usan para no bloquear estos servidores. Una línea que empieza por `#` se ignora. |

> Each project decides how to apply these lists. Check the README of the project that downloads them.
>
> Cada proyecto decide cómo aplicar estas listas. Consulte el README del proyecto que las descarga.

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
