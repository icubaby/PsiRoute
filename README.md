<div align="center">

<img src=".github/banner.svg" width="100%" alt="PsiRoute" />

<br/>
<br/>

<p>
  <a href="LICENSE"><img src=".github/badges/license.svg" alt="All Rights Reserved" height="40" /></a>
  &nbsp;
  <img src=".github/badges/countries.svg" alt="31 Countries" height="40" />
  &nbsp;
  <img src=".github/badges/socks5.svg" alt="SOCKS5 127.0.0.1" height="40" />
  &nbsp;
  <img src=".github/badges/noaccount.svg" alt="No Account Needed" height="40" />
</p>
<p>
  <img src=".github/badges/unlimited.svg" alt="Unlimited Traffic" height="40" />
  &nbsp;
  <img src=".github/badges/autoheal.svg" alt="Auto-Reconnect" height="40" />
</p>

<br/>

**A bold, ultra-lightweight multi-location pure Psiphon SOCKS5 gateway — zero accounts, 31 countries, built for any proxy panel or Linux server.**

*No login required. Official pure Psiphon core. Unlimited traffic. Zero host route interference.*

</div>

<br/>

<img src=".github/sections/why.svg" width="380" alt="Why PsiRoute" />

<table>
<tr>
<td width="50%" valign="top">

**Zero accounts or login**

No sign-up, no email, no tokens, and no connection limits per account. Install PsiRoute, pick any of the **31 countries**, and go live in seconds.

</td>
<td width="50%" valign="top">

**Zero host impact**

Every country runs as a standalone localhost **SOCKS5** listener (`127.0.0.1:<PORT>`) without touching your VPS routing table, SSH session, or firewall.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Unlimited free traffic**

Powered by the official pure **Psiphon tunnel core** with **unlimited bandwidth**, compact Go memory tuning (`GOGC=50`, `GOMAXPROCS=1`), and low-priority scheduling (`Nice=10`) for ultra-low RAM and CPU usage.

</td>
<td width="50%" valign="top">

**Auto-Panel Outbound Sync**

Automatically detects **3x-ui / x-ui**, **Marzban**, **PasarGuard**, and **Marzneshin** — creating, updating ports, and removing `PsiRoute-<CODE>` outbounds automatically (with auto-backup before every write).

</td>
</tr>
</table>

<br/>

<img src=".github/sections/preview.svg" width="380" alt="Interactive Panel" />

<div align="center">
  <img src=".github/panel-preview.svg" width="98%" alt="PsiRoute Interactive Panel" />
</div>

<br/>

<img src=".github/sections/features.svg" width="380" alt="Features" />

<table>
<tr>
<td valign="top" width="190"><b>[1] Status Dashboard</b></td>
<td>Live table displaying every country's status, local <code>127.0.0.1</code> port, real-time <b>CPU / RAM</b>, uptime, and verified exit IP.</td>
</tr>
<tr>
<td valign="top"><b>[2] Auto-Best Connect</b></td>
<td>Quickly launch 1–5 top Psiphon locations in one step without configuring anything manually.</td>
</tr>
<tr>
<td valign="top"><b>[3] Start Location</b></td>
<td>Start one or multiple countries manually using comma, dot, or range syntax (e.g. <code>1</code>, <code>1,5,12</code>, or <code>1-3</code>).</td>
</tr>
<tr>
<td valign="top"><b>[4] Stop Location</b></td>
<td>Shows only currently running countries and lets you stop selected IDs or type <code>all</code>.</td>
</tr>
<tr>
<td valign="top"><b>[5] Change IP (Rotate)</b></td>
<td>Instantly fetch a fresh IP + live ping for any active country with a simple <code>[Y/n]</code> prompt until you find an IP you like.</td>
</tr>
<tr>
<td valign="top"><b>[6] Change Port</b></td>
<td>Reassign any country's local SOCKS5 port within the safe private range <code>40000–60000</code> with conflict checks.</td>
</tr>
<tr>
<td valign="top"><b>[7] Speed &amp; Ping Test</b></td>
<td>Measures real SOCKS5 latency, end-to-end <b>Packet Loss (%)</b>, Cloudflare download throughput, and live <b>City / ISP</b> info for each exit IP.</td>
</tr>
<tr>
<td valign="top"><b>[8] Update PsiRoute</b></td>
<td>One-click self-update directly from GitHub while keeping all your ports and active nodes intact.</td>
</tr>
<tr>
<td valign="top"><b>[9] Uninstall</b></td>
<td>Zero-residue cleanup of all systemd units, Psiphon binaries, cache, logs, and the global <code>pr</code> command.</td>
</tr>
</table>

<br/>

<img src=".github/sections/locations.svg" width="380" alt="Supported Locations" />

**31 Free Countries (Unlimited Traffic • No Login Required)**

<table>
<thead>
<tr><th>ID</th><th>Flag</th><th>Country</th><th>Port</th><th>ID</th><th>Flag</th><th>Country</th><th>Port</th></tr>
</thead>
<tbody>
<tr><td align="center"><code>1</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e9-1f1ea.svg" width="20" alt="DE" /></td><td>Germany (<code>DE</code>)</td><td align="center"><code>42101</code></td><td align="center"><code>17</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f5-1f1f1.svg" width="20" alt="PL" /></td><td>Poland (<code>PL</code>)</td><td align="center"><code>42117</code></td></tr>
<tr><td align="center"><code>2</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f3-1f1f1.svg" width="20" alt="NL" /></td><td>Netherlands (<code>NL</code>)</td><td align="center"><code>42102</code></td><td align="center"><code>18</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e8-1f1ff.svg" width="20" alt="CZ" /></td><td>Czechia (<code>CZ</code>)</td><td align="center"><code>42118</code></td></tr>
<tr><td align="center"><code>3</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1fa-1f1f8.svg" width="20" alt="US" /></td><td>United States (<code>US</code>)</td><td align="center"><code>42103</code></td><td align="center"><code>19</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f7-1f1f4.svg" width="20" alt="RO" /></td><td>Romania (<code>RO</code>)</td><td align="center"><code>42119</code></td></tr>
<tr><td align="center"><code>4</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ec-1f1e7.svg" width="20" alt="GB" /></td><td>United Kingdom (<code>GB</code>)</td><td align="center"><code>42104</code></td><td align="center"><code>20</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e7-1f1ec.svg" width="20" alt="BG" /></td><td>Bulgaria (<code>BG</code>)</td><td align="center"><code>42120</code></td></tr>
<tr><td align="center"><code>5</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1eb-1f1f7.svg" width="20" alt="FR" /></td><td>France (<code>FR</code>)</td><td align="center"><code>42105</code></td><td align="center"><code>21</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ed-1f1fa.svg" width="20" alt="HU" /></td><td>Hungary (<code>HU</code>)</td><td align="center"><code>42121</code></td></tr>
<tr><td align="center"><code>6</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e8-1f1e6.svg" width="20" alt="CA" /></td><td>Canada (<code>CA</code>)</td><td align="center"><code>42106</code></td><td align="center"><code>22</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f8-1f1f0.svg" width="20" alt="SK" /></td><td>Slovakia (<code>SK</code>)</td><td align="center"><code>42122</code></td></tr>
<tr><td align="center"><code>7</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e8-1f1ed.svg" width="20" alt="CH" /></td><td>Switzerland (<code>CH</code>)</td><td align="center"><code>42107</code></td><td align="center"><code>23</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ed-1f1f7.svg" width="20" alt="HR" /></td><td>Croatia (<code>HR</code>)</td><td align="center"><code>42123</code></td></tr>
<tr><td align="center"><code>8</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f8-1f1ea.svg" width="20" alt="SE" /></td><td>Sweden (<code>SE</code>)</td><td align="center"><code>42108</code></td><td align="center"><code>24</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f7-1f1f8.svg" width="20" alt="RS" /></td><td>Serbia (<code>RS</code>)</td><td align="center"><code>42124</code></td></tr>
<tr><td align="center"><code>9</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1eb-1f1ee.svg" width="20" alt="FI" /></td><td>Finland (<code>FI</code>)</td><td align="center"><code>42109</code></td><td align="center"><code>25</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ee-1f1ea.svg" width="20" alt="IE" /></td><td>Ireland (<code>IE</code>)</td><td align="center"><code>42125</code></td></tr>
<tr><td align="center"><code>10</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f3-1f1f4.svg" width="20" alt="NO" /></td><td>Norway (<code>NO</code>)</td><td align="center"><code>42110</code></td><td align="center"><code>26</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ea-1f1ea.svg" width="20" alt="EE" /></td><td>Estonia (<code>EE</code>)</td><td align="center"><code>42126</code></td></tr>
<tr><td align="center"><code>11</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e9-1f1f0.svg" width="20" alt="DK" /></td><td>Denmark (<code>DK</code>)</td><td align="center"><code>42111</code></td><td align="center"><code>27</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f1-1f1fb.svg" width="20" alt="LV" /></td><td>Latvia (<code>LV</code>)</td><td align="center"><code>42127</code></td></tr>
<tr><td align="center"><code>12</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e6-1f1f9.svg" width="20" alt="AT" /></td><td>Austria (<code>AT</code>)</td><td align="center"><code>42112</code></td><td align="center"><code>28</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ef-1f1f5.svg" width="20" alt="JP" /></td><td>Japan (<code>JP</code>)</td><td align="center"><code>42128</code></td></tr>
<tr><td align="center"><code>13</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e7-1f1ea.svg" width="20" alt="BE" /></td><td>Belgium (<code>BE</code>)</td><td align="center"><code>42113</code></td><td align="center"><code>29</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f8-1f1ec.svg" width="20" alt="SG" /></td><td>Singapore (<code>SG</code>)</td><td align="center"><code>42129</code></td></tr>
<tr><td align="center"><code>14</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ee-1f1f9.svg" width="20" alt="IT" /></td><td>Italy (<code>IT</code>)</td><td align="center"><code>42114</code></td><td align="center"><code>30</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ee-1f1f3.svg" width="20" alt="IN" /></td><td>India (<code>IN</code>)</td><td align="center"><code>42130</code></td></tr>
<tr><td align="center"><code>15</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1ea-1f1f8.svg" width="20" alt="ES" /></td><td>Spain (<code>ES</code>)</td><td align="center"><code>42115</code></td><td align="center"><code>31</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1e6-1f1fa.svg" width="20" alt="AU" /></td><td>Australia (<code>AU</code>)</td><td align="center"><code>42131</code></td></tr>
<tr><td align="center"><code>16</code></td><td align="center"><img src="https://cdn.jsdelivr.net/gh/twitter/twemoji@14.0.2/assets/svg/1f1f5-1f1f9.svg" width="20" alt="PT" /></td><td>Portugal (<code>PT</code>)</td><td align="center"><code>42116</code></td></tr>
</tbody>
</table>

<br/>

<img src=".github/sections/install.svg" width="380" alt="Quick Install" />

**Supported OS: Ubuntu 20.04 / 22.04 / 24.04 & Debian 11 / 12 (`x86_64`).**

**1. Install PsiRoute on your Linux server:**

```bash
git clone https://github.com/icubaby/PsiRoute.git
cd PsiRoute
sudo bash scripts/install.sh
```

**2. Launch the interactive panel:**

```bash
pr
```

- Select **`[3] Start Location`** and pick any country ID (e.g. `1` for Germany, `2` for Netherlands, `3` for USA).
- Select **`[1] Status Dashboard`** to view your active local SOCKS5 port (e.g. `127.0.0.1:42101`) and verified Exit IP.

**3. Connect your proxy panel (SOCKS5 Outbound):**

> [!IMPORTANT]
> Every PsiRoute SOCKS5 port is strictly bound to **`127.0.0.1`** (loopback only) and is **never** exposed to the public internet. Plug it into any panel or outbound config (Xray, sing-box, Clash, etc.):

```json
{
  "tag": "pr-de",
  "protocol": "socks",
  "settings": {
    "servers": [
      {
        "address": "127.0.0.1",
        "port": 42101
      }
    ]
  }
}
```

<br/>

<img src=".github/sections/architecture.svg" width="380" alt="Architecture" />

```text
PsiRoute/
├── .github/
│   ├── banner.svg           Crimson Psiphon hero banner
│   ├── panel-preview.svg    Interactive CLI panel mockup
│   ├── badges/              Custom neobrutalist SVG badges
│   └── sections/            Custom neobrutalist section headers
├── bin/
│   └── pr                   Global CLI entrypoint (/usr/local/bin/pr)
├── core/
│   ├── common.sh            Muted crimson ANSI theme & helpers
│   ├── runner.sh            Per-country Psiphon tunnel runner
│   └── service.sh           Systemd lifecycle, Auto-Best & dashboard
├── modules/
│   ├── locations.sh         31-country registry
│   ├── panel_sync.sh        Auto outbound sync (3x-ui, Marzban, PasarGuard, Marzneshin)
│   ├── tools.sh             Speedtest, packet loss check & self-updater
│   ├── uninstall.sh         Zero-residue clean uninstaller
│   └── watchdog.sh          Background fixed-location auto-reconnect
├── scripts/
│   └── install.sh           One-click Ubuntu / Debian installer
├── LICENSE                  Strict Proprietary License (All Rights Reserved)
└── README.md
```

<br/>

<img src=".github/sections/stars.svg" width="380" alt="Star History" />

<a href="https://www.star-history.com/#icubaby/PsiRoute&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=icubaby/PsiRoute&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=icubaby/PsiRoute&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=icubaby/PsiRoute&type=Date" width="80%" />
  </picture>
</a>

<br/>
<br/>

<img src=".github/sections/support.svg" width="380" alt="Support the Project" />

**Countless late nights and a lot of coffee went into this.** If PsiRoute powers your setup, a small crypto tip goes straight back into keeping it fast, lightweight, and free for everyone.

<table>
  <tr>
    <td align="center" width="180"><img src=".github/badges/coin-btc.svg" alt="Bitcoin" height="36" /></td>
    <td><code>bc1qx48j9lj989y5c9z8ewpgul2ed69mr50j97a0sk</code></td>
  </tr>
  <tr>
    <td align="center"><img src=".github/badges/coin-eth.svg" alt="Ethereum" height="36" /></td>
    <td><code>0xF2ba522fD846F83D84131D433f56F885740cFc47</code></td>
  </tr>
  <tr>
    <td align="center"><img src=".github/badges/coin-ltc.svg" alt="Litecoin" height="36" /></td>
    <td><code>ltc1qh6y8ld27fdleuy3r7gykxxg38rkawl7adzc0dw</code></td>
  </tr>
  <tr>
    <td align="center"><img src=".github/badges/coin-ton.svg" alt="TON" height="36" /></td>
    <td><code>UQBGN4jXPW44cWQ20EGWqX7sU6K4RlYbnolc3IHoT3UWtmvW</code></td>
  </tr>
</table>

<br/>

<img src=".github/sections/license.svg" width="380" alt="License & Copyright" />

**PsiRoute is proprietary software. © 2026 icubaby — all rights reserved.**

It is published strictly for personal, non-commercial self-hosting on your own Linux server. The following actions are **strictly prohibited** without prior signed written permission:

- Copying, mirroring, or republishing this repository or any part of it on GitHub, Telegram, or third-party platforms.
- Selling, reselling, bundling, or commercially exploiting PsiRoute or any derivative work.
- Modifying, white-labeling, rebranding, or removing any **PsiRoute** attribution, logos, or copyright notices.
- Claiming authorship of the project.

Unauthorized use or redistribution will result in immediate **DMCA takedown enforcement** and legal action.

<br/>

<div align="center">

<a href="LICENSE"><img src=".github/badges/license.svg" alt="All Rights Reserved" height="42" /></a>

</div>
