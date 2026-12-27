<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/banner-en-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/banner-en-light.png">
  <img src="assets/banner-en-card.png" alt="Doti for kids www.doti.top · Screen time for kids · an OpenWrt router package · No fixed slots · Slows down, never cuts off" width="880">
</picture>

[![Release](https://img.shields.io/github/v/release/xautlx/doti-kids-router?label=Release)](../../releases)
[![OpenWrt](https://img.shields.io/badge/OpenWrt-22.03%2B-00B5E2?logo=openwrt&logoColor=white)](https://openwrt.org/)
[![Arch](https://img.shields.io/badge/arch-all%20(pure%20script)-6d4ce8)](#technical-features)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue)](LICENSE)

**[Homepage doti.top](https://doti.top/?lang=en&hmsr=oss)** · **[Quick Start](https://doti.top/quick-start.html?lang=en&hmsr=oss)** · WeChat mini program “一点守护” · [中文](README.md)

</div>

---

Doti is screen time for kids, handled by your OpenWrt router. The kids' internet **runs a while, then slows a while**, on its own — no fixed time slots to wait for. When time's up it just slows down and never cuts off, so messages and homework lookups still work. Parents manage everything from the WeChat mini program “一点守护”, and nothing gets installed on the kids' devices.

| Automatic | Flexible | Never offline | Nothing to install |
|---|---|---|---|
| Runs a while, slows a while, on its own | The clock starts whenever the kids start | Time's up only slows things down; messages still go through | Lives on the router; nothing on the kids' devices |

## How it fits together

![How it fits together](assets/architecture-en.png)

- **Router package (this repository)**: timing, slow-downs, site blocking and the kids' Wi-Fi; rules are enforced on the router.
- **WeChat mini program “一点守护”**: for parents. At home it talks to the router directly, skipping the cloud; away from home it goes through the cloud.
- **Cloud service**: when parents are away from home, it delivers their actions from the mini program to the router within seconds.

## Screenshots

Parent side: status, a kid network's rules, today's usage, usage history

![Parent side](screenshots/parent-zh@2x.png)

Kid side: joining, network open, network resting, asking a parent for time

![Kid side](screenshots/kid-zh@2x.png)

## Which routers it runs on

Check these two before installing:

- **System**: OpenWrt 22.03 or later (needs firewall4); derivatives such as ImmortalWrt, Kwrt and iStoreOS work too; 24.10 recommended for a fresh flash.
- **Space**: at least 800 KB free, so 8 MB-flash routers work; pure script, any CPU architecture.

- **Tested** (✓ = tested and passed, covering install, online upgrade and everyday features):

  <table>
    <thead>
      <tr>
        <th rowspan="2">Device / platform</th>
        <th colspan="4">OpenWrt</th>
        <th colspan="4">ImmortalWrt</th>
        <th>Kwrt</th>
        <th>iStoreOS</th>
      </tr>
      <tr>
        <th>22.03</th><th>23.05</th><th>24.10</th><th>25.12</th>
        <th>23.05</th><th>24.10</th><th>25.12</th><th>snapshot</th>
        <th>25.12</th>
        <th>25.12</th>
      </tr>
    </thead>
    <tbody>
      <tr><td>Phicomm K2P (MT7621)</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>Phicomm K2 (MT7620, 8 MB flash)</td><td align="center">✓³</td><td align="center"></td><td align="center">✓³</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>360T7 (MT7981)</td><td align="center"></td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓¹</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>JD Cloud RE-SS-01 (IPQ6000)</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center">✓²</td><td align="center"></td><td align="center"></td></tr>
      <tr><td>x86_64 virtual machine</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td></tr>
      <tr><td>aarch64 virtual machine (armsr)</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center"></td></tr>
      <tr><td>mips virtual machine (malta)</td><td align="center"></td><td align="center"></td><td align="center">✓</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
    </tbody>
  </table>

  1. 360T7 runs the ImmortalWrt 25.12 closed-source driver build.
  2. ImmortalWrt snapshot (2025-08-18); this device has no stable release.
  3. Small-flash routers such as 8 MB models (less than 3 MB writable space): the doorbell component mosquitto (about 160 KB with its libraries) is not installed; the doorbell connects through the system's built-in nc instead, remote actions still arrive instantly, and the space is kept for online upgrades.

  Empty cells are untested (some because the device does not support that system). Other models: reports welcome (please include the model and system version in the issue).

## Quick start

1. **Check your router against the requirements above** (if it doesn't qualify, flash OpenWrt 24.10 first).
2. **SSH into the router and run** (about 20 seconds):

   ```sh
   cd /tmp && wget -O install.sh https://gitee.com/xautlx/doti-kids-router/raw/main/install.sh && sh install.sh
   ```

3. **Open the router's web page “Services → 一点守护”**, scan the codes on that page with your phone and follow the steps to pair with the WeChat mini program “一点守护”.

| | GitHub Pages | Faster in China |
|---|---|---|
| Homepage | [xautlx.github.io/doti-kids-router](https://xautlx.github.io/doti-kids-router/?lang=en) | [doti.top](https://doti.top/?lang=en&hmsr=oss) |
| Quick Start | [xautlx.github.io/doti-kids-router/quick-start.html](https://xautlx.github.io/doti-kids-router/quick-start.html?lang=en) | [doti.top/quick-start.html](https://doti.top/quick-start.html?lang=en&hmsr=oss) |

Packages are in [Releases](../../releases) (also on gitee); see [CHANGELOG.md](CHANGELOG.md) for what changed in each version.

## Why

- **Homework's done, but they have to wait for the time slot**: typical parental controls only know “online from X to Y”, so finishing early means sitting around; a daily total just gets used up in one long sitting.
- **Time's up, but they can't stop**: a hard cut-off lands mid-chat or mid-search, and the bargaining starts — leaving the parent as the bad guy.
- **Too many devices**: per-device rules mean switching from the phone to the tablet when time's up; no single device goes over, but the total does.

Too loose and they get hooked; too strict and it hurts the relationship. Doti takes another route: the internet is always there, only the speed takes turns, and the router is the one saying “time's up”.

## How it works for families

![How it works for families: no fixed time slots · slows down on time · open it up remotely · full speed comes back](assets/how-en.png)

Also:

- 🔌 **Wired devices too**: assign one of the router's LAN ports to a kid's network, and TV boxes and other cabled devices follow the same rules — slowed, blocked and clocked together with the kid's Wi-Fi; cable-only networks without a kid Wi-Fi can be managed as well.
- 🌙 **Fixed periods**: bedtime, meals and online classes get their own schedule — always slow or always open.
- ⏱ **Daily limit**: once the day's total is used up, no new rounds start.
- 🚫 **Site blocking**: adult, gambling and scam sites are always blocked; games, short videos and streaming can be blocked per kid, plus your own list.
- 👨‍👩‍👧 **Per kid, not per device**: up to three kids' Wi-Fi networks with their own rules; all of one kid's devices share one clock; a shared living-room TV can have its own network; the parents' Wi-Fi is never limited.
- 📲 **Open it up on the spot**: online class, research, a reward for finishing a book — one tap in the mini program opens it up, even when you're out.
- 📖 **Earn time with a check-in**: kids can send a photo of their reading or homework to ask for more time — building the habit along the way.
- 📊 **Usage records**: today's usage by hour and by device, plus trends over 7 days, 1 month, 6 months and 1 year.
- 👴 **The whole family**: all it takes is WeChat — grandparents join with one tap on an invite; kids need no account.

The durations above are only examples — parents set their own.

## Peace of mind

- **Time, not content**: Doti manages speed and duration only; it never records which sites kids visit.
- **At home, straight to the router**: at home the phone talks to the router directly, skipping the cloud; the cloud only relays actions when you are away.
- **Wi-Fi passwords stay home**: parents' and kids' Wi-Fi passwords live only on the router and your own devices.
- **Only status and troubleshooting info is reported**: software version, running state, error counts, and Doti's own run log when troubleshooting installs and use (MAC addresses, Wi-Fi names and passwords removed); nothing about kids' devices, and it is deleted when you unbind.
- **Open source, open to inspection**: the router software is this repository; packages are built reproducibly by GitHub Actions from public code.

## What installing changes on your router

- Creates up to 3 kid networks (separate subnets, moved automatically on conflict) and the parents' Wi-Fi; your existing Wi-Fi and LAN stay as they are.
- Sets the time zone to China time if it is UTC; turns off flow offloading (rate limiting doesn't work with it).
- If root had no password, it is set to the parents' Wi-Fi password after binding; a password you set yourself is left alone.
- Missing dependencies are installed automatically; your package feed configuration is not changed.
- Uninstalling (web page “Services → 一点守护” → “Advanced”) reverts these changes, except the time zone and flow offloading.

## Technical features

- **Pure script, any architecture**: written in ucode, no compiled binaries, light enough for old routers.
- **Slow down, never cut off**: rotates open and slow periods by the rules; nftables limits bandwidth and caps UDP packet rate, connections stay up.
- **One rulebook for wired and wireless**: LAN ports assigned to a kid network follow the same rules; if pushing rules fails the network opens up, and rules are re-applied after recovery.
- **Timed per kid, not per device**: devices on one kid network share a clock; time counts actual traffic, minus each device's background noise.
- **DNS blocking that sticks**: a dnsmasq per kid network with port-53 hijacking; optional DoT / DoH blocking.
- **Home LAN left alone by default**: printers and the NAS aren't timed or slowed; configurable.
- **Local first, privacy first**: managed directly over the LAN with signed tickets; the WAN side is refused.
- **Reproducible builds, signed updates**: checkable against the published SHA256; online updates are verified before install and roll back on failure.

## Layout

| Path | Contents |
|---|---|
| `files/` | Main package `doti-kids-router` |
| `updater/` | The `doti-kids-router-updater` updater |
| `blocklist/` | Site blocklists (always-on, games, short video & live streaming, films & series) |
| `build.py` | Build script; see the header comment for building it yourself |
| `install.sh` | One-command install script |

## Feedback

- Install problems or bugs: open an [issue](../../issues) with the router model, OpenWrt version and installer output.

## License

[Apache-2.0](LICENSE): free to use, modify, use commercially and redistribute. The names “一点守护” and “Doti” and their logos are not covered — see [NOTICE](NOTICE).

About the site blocklists in `blocklist/`: the adult and gambling domains in the always-on list (`always.txt`) come from [StevenBlack/hosts](https://github.com/StevenBlack/hosts) (MIT); the optional lists for games, short video & live streaming, and films & series were collected from public information on the internet. Each file explains what it includes at the top. Additions and corrections are welcome via issues.
