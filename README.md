<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/banner-zh-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/banner-zh-light.png">
  <img src="assets/banner-zh-card.png" alt="一点守护 www.doti.top · 孩子上网时间管理 · OpenWrt 路由器插件 · 不用等固定时段 · 到点只限速不断网" width="880">
</picture>

[![Release](https://img.shields.io/github/v/release/xautlx/doti-kids-router?label=Release)](../../releases)
[![OpenWrt](https://img.shields.io/badge/OpenWrt-22.03%2B-00B5E2?logo=openwrt&logoColor=white)](https://openwrt.org/)
[![Arch](https://img.shields.io/badge/架构-all（纯脚本）-6d4ce8)](#技术特点)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue)](LICENSE)

**[项目主页 doti.top](https://doti.top/?hmsr=oss)** · **[快速开始](https://doti.top/quick-start.html?hmsr=oss)** · 微信小程序「一点守护」 · [English](README_en.md)

</div>

---

一点守护是装在家里 OpenWrt 路由器上的孩子上网时间管理插件：孩子的网**用一会儿、慢一会儿**自动轮换，不用等固定时段；到点只限速、不断网，消息、查资料照常能用。家长在微信小程序「一点守护」里管理，孩子的设备上什么都不用装。

| 自动管 | 不固定 | 不断网 | 零安装 |
|---|---|---|---|
| 用一会儿、慢一会儿，自动轮换 | 孩子什么时候开始用，就从什么时候计时 | 到点只限速，消息照常收发 | 装在路由器上，孩子设备什么都不用装 |

## 整体架构

![整体架构](assets/architecture-zh.png)

- **路由器插件（本仓库）**：计时、限速、网站屏蔽、孩子 WiFi，规则在路由器上执行。
- **微信小程序「一点守护」**：家长管理用。在家时直接和路由器通信，不经过云端；不在家时经云端远程管理。
- **云端服务**：家长不在家时，把小程序里的操作几秒内送到路由器。

## 界面一览

家长端：状态、孩子网络的规则、今天的上网记录、历史统计

![家长端](screenshots/parent-zh@2x.png)

孩子端：加入、网络开放中、网络休息中、找家长要时间

![孩子端](screenshots/kid-zh@2x.png)

## 能装在哪些路由器上

装之前先对一下这两条：

- **系统**：OpenWrt 22.03 及以上（需要 firewall4），ImmortalWrt、Kwrt、iStoreOS 等衍生固件也行；新刷机建议 24.10。
- **空间**：剩余 800KB 以上，8MB 闪存也能装；纯脚本，不分 CPU 架构。

- **实测**（✓ 为测过并通过，含安装、在线升级和日常功能）：

  <table>
    <thead>
      <tr>
        <th rowspan="2">设备 / 平台</th>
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
      <tr><td>斐讯 K2P（MT7621）</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>斐讯 K2（MT7620，8MB 闪存）</td><td align="center">✓³</td><td align="center"></td><td align="center">✓³</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>360T7（MT7981）</td><td align="center"></td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓¹</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
      <tr><td>京东云 RE-SS-01（IPQ6000）</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center">✓²</td><td align="center"></td><td align="center"></td></tr>
      <tr><td>x86_64 虚拟机</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center">✓</td></tr>
      <tr><td>aarch64 虚拟机（armsr）</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center">✓</td><td align="center"></td><td align="center">✓</td><td align="center"></td></tr>
      <tr><td>mips 虚拟机（malta）</td><td align="center"></td><td align="center"></td><td align="center">✓</td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
    </tbody>
  </table>

  1. 360T7 用的是 ImmortalWrt 25.12 闭源驱动版。
  2. ImmortalWrt snapshot（2025-08-18），这台没有正式版固件。
  3. 闪存只有 8MB 这类小闪存路由器（可写空间不到 3MB）：不装门铃组件 mosquitto（连同它带的库约占 160KB），改用系统自带的 nc 连门铃，远程操作照样即时送达，省下的空间留给在线升级。

  空着的格子是没测过（有的是这台设备不支持那个系统）。其他型号欢迎试装反馈（提 issue 时请写上型号和系统版本）。

## 快速开始

1. **对照上面的要求，确认路由器能装**（不符合的先刷 OpenWrt 24.10）。
2. **SSH 进路由器执行**（约 20 秒）：

   ```sh
   cd /tmp && wget -O install.sh https://gitee.com/xautlx/doti-kids-router/raw/main/install.sh && sh install.sh
   ```

3. **打开路由器后台「服务 → 一点守护」页面**，用手机扫页面上的码，跟着提示绑定到微信小程序「一点守护」。

| | 国内访问更快 | GitHub Pages |
|---|---|---|
| 项目主页 | [doti.top](https://doti.top/?hmsr=oss) | [xautlx.github.io/doti-kids-router](https://xautlx.github.io/doti-kids-router/) |
| 快速开始 | [doti.top/quick-start.html](https://doti.top/quick-start.html?hmsr=oss) | [xautlx.github.io/doti-kids-router/quick-start.html](https://xautlx.github.io/doti-kids-router/quick-start.html) |

安装包在 [Releases](../../releases)（国内也可在 gitee 下载），各版本改动见 [CHANGELOG.md](CHANGELOG.md)。

## 为什么做

- **做完作业，却要干等固定时段**：常见的家长控制只认「几点到几点能上网」，孩子早早写完作业也只能等；按每天总时长管，孩子又会攒着一口气用完。
- **时间到了，却怎么也停不下来**：一到点就断网，孩子正聊着、正查着就被掐断，于是讨价还价、一拖再拖，家长只能当「坏人」。
- **设备一多就管不过来**：按设备设规则，手机到点了换平板，每台都没超，加起来早超了。

放任怕沉迷，硬管伤感情。一点守护换个思路：网一直都在，只是快慢自动安排，「时间到了」交给路由器来说。

## 怎么管

![怎么管：不用等固定时段 · 到点自动限速 · 远程临时开放 · 网速自动恢复](assets/how-zh.png)

另外还能：

- 🔌 **有线设备一起管**：把路由器的一个网口划入孩子网络，电视、机顶盒这类插网线的设备也按同样的规则限速、屏蔽、计时，时长和孩子 WiFi 合在一起算；只用网线、不开孩子 WiFi 的网络也能纳入管控。
- 🌙 **固定时段**：睡觉、吃饭、网课时段单独安排，到点一直限速或一直开放。
- ⏱ **每天最多**：一天累计用满就不再开新一轮。
- 🚫 **网站屏蔽**：成人、赌博、诈骗始终屏蔽；游戏、短视频、影视按孩子单独打开，也能自己加网站。
- 👨‍👩‍👧 **按孩子管，不按设备管**：最多三个孩子 WiFi，各用各的规则，一个孩子的几台设备时长算在一起；共用的客厅电视也可以单独一个网络；家长 WiFi 不受限。
- 📲 **临时开放**：孩子临时要用（网课、查资料、读完书的奖励），家长在小程序里点一下就开，人在外面也能点。
- 📖 **打卡要时间**：孩子拍照阅读打卡、作业打卡发给家长要时间，顺便把读书、按时写作业养成习惯。
- 📊 **上网记录**：今天每小时、每台设备用了多久；还能看近 7 天、1 个月、半年、1 年的趋势。
- 👴 **全家一起管**：只要微信，爷爷奶奶点一下邀请就能一起管；孩子不用注册任何账号。

上面的时长都只是示例，家长按孩子的情况自己设。

## 使用安心

- **只管时间，不看内容**：只管网速和时长，不记录孩子访问了哪些网站。
- **在家操作直连路由器**：在家时手机直接和路由器通信，不经过云端；不在家时才经云端转送。
- **WiFi 密码不上云**：家长和孩子的 WiFi 密码只存在家里的路由器和你们自己的设备上。
- **上报的只有状态和排查用的信息**：程序版本、运行状态、出错次数，以及排查安装和使用问题时一点守护自己的运行日志（去掉 MAC 地址、WiFi 名和密码），不带孩子设备的信息，解除绑定时删除。
- **程序开源可查**：路由器上的程序就是这个仓库，安装包由 GitHub Actions 从公开代码构建，可复现。

## 安装时会改路由器上的什么

- 新建最多 3 个孩子网络（独立网段，冲突时自动换）和家长 WiFi，原来的 WiFi 和局域网不动。
- 时区是 UTC 的改成北京时间；关闭流量卸载（否则限速不生效）。
- root 密码原来没设的，绑定后设成家长 WiFi 密码；自己设过的不动。
- 缺的依赖自动补装，系统的软件源配置不改。
- 卸载（后台「服务 → 一点守护」→「高级管理」）时还原以上改动，时区、流量卸载除外。

## 技术特点

- **纯脚本、跨架构**：ucode 写成，无编译产物，占用小，老路由器也跑得动。
- **限速不断网**：按规则轮换开放和限速，nftables 限带宽并压低 UDP 包频，连接不断。
- **有线无线一套规则**：网口划入孩子网络同样管；规则下发失败自动放行，恢复后重新下发。
- **按孩子计时，不按设备**：同一孩子网络的设备合并计时，按实际流量计时、扣除后台底噪。
- **DNS 屏蔽绕不过去**：每个孩子网络独立 dnsmasq，劫持 53 端口；可选拦截 DoT / DoH。
- **家里局域网默认不管**：访问打印机、NAS 不计时、不限速，可改。
- **在家直连，隐私优先**：局域网直连管理，签名票据鉴权，WAN 侧一律拒绝。
- **可复现构建、签名升级**：可和发布的 SHA256 比对；在线升级验签后安装，失败自动回滚。

## 目录

| 路径 | 内容 |
|---|---|
| `files/` | 主程序 `doti-kids-router` |
| `updater/` | 升级程序 `doti-kids-router-updater` |
| `blocklist/` | 网站屏蔽名单（始终屏蔽、游戏、短视频和直播、影视） |
| `build.py` | 打包脚本，自行打包详见文件头注释 |
| `install.sh` | 一键安装脚本 |

## 反馈

- 装不上、用着有问题：提 [issue](../../issues)，写上路由器型号、OpenWrt 版本和安装输出。
- 和其他家长交流、提需求：加入[微信用户群](https://doti.top/quick-start.html?hmsr=oss#group)（快速开始页上方显示最新的群二维码）。

## 许可证

[Apache-2.0](LICENSE)：可以自由使用、修改、商用和再分发。「一点守护」「Doti」的名称和图文标识不在授权范围内，详见 [NOTICE](NOTICE)。

关于网站屏蔽名单（`blocklist/` 目录）：始终屏蔽名单（`always.txt`）里的成人、赌博类域名取自 [StevenBlack/hosts](https://github.com/StevenBlack/hosts)（MIT）；游戏、短视频和直播、影视三个可选分类的名单，是我们从互联网公开信息收集整理的。每个文件开头写了收录规则，欢迎提 issue 补充或纠错。
