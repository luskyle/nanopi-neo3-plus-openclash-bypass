# NanoPi NEO3 Plus + FriendlyWrt + OpenClash 旁路由实践

这是一个真实部署与故障排查记录：在 **FriendlyElec NanoPi NEO3 Plus（1GB，RK3528A）** 上运行 FriendlyWrt 25.12，安装 OpenClash/Mihomo，把单网口设备配置为主路由旁的透明代理网关，并记录 SD 卡刷写、DNS、IPv6、策略组、Windows/Linux 客户端、Android Play 商店调试，以及最关键的**断网恢复方法**。项目也记录了主路由为蜂窝 CPE 时，如何让 CPE 下的设备直接取得 NanoPi 分配的地址。

> 先读精简版：[LESSONS.md](LESSONS.md)。它只保留已验证的结论、证据边界、最短排查流程和可执行脚本；其他文档作为部署与恢复参考。

> 免责声明：本文是个人实践记录，不构成对任何第三方固件、订阅、节点或 APK 的安全担保。刷机、改网段和写块设备都有风险，请先备份并确认目标设备。仓库不包含任何订阅地址、节点密码、账号令牌、WiFi 密码或设备私钥。

## 先看这里：紧急恢复

完整操作手册见 [docs/recovery.md](docs/recovery.md)。如果现在全屋设备拿不到 IP，优先看下面三种情况。

### 情况 A：主路由 WiFi 还在，但所有设备拿不到 IP

这通常是因为：**主路由 DHCP 被关闭，唯一 DHCP 服务器 NanoPi 又离线了**。先恢复普通上网，不要在故障状态继续折腾 OpenClash。

1. 保持一台电脑的 WiFi 连接手机热点，用于查资料或远程沟通。
2. 用网线把电脑接到主路由 LAN 口。
3. 在电脑上运行：

   ```bash
   bash scripts/emergency-router-access.sh eno1 192.168.8.1
   ```

   脚本只给有线网卡添加临时静态地址 `192.168.8.222/24`，并设置 `never-default`，不会抢走 WiFi 的默认路由。
4. 浏览器打开 `http://192.168.8.1`。
5. 登录主路由，把 **DHCP 服务器重新打开并保存**。此时全网恢复普通上网，设备会获得 `192.168.8.x`，网关/DNS 为主路由 `192.168.8.1`，暂时绕过 OpenClash。
6. 修好 NanoPi 并确认 `192.168.8.250` 可访问后，再关闭主路由 DHCP，让 NanoPi 重新作为唯一 DHCP。

应急脚本当前默认主路由在 `192.168.8.1`。如果实际地址不同，把第二个参数换成刚确认的真实网关，例如曾经出现过的 `192.168.9.1`。

### 情况 B：主路由进不去，旧地址 `192.168.8.1` 无响应

不要假设主路由坏了，也不要只尝试旧地址。本项目曾实际遇到过主路由从 `192.168.8.1` 变成 `192.168.9.1`：

- 主路由 WiFi 名称和 MAC 没变，WiFi 仍在广播；
- 但 LAN 网段从 `192.168.8.0/24` 变成了 `192.168.9.0/24`；
- 所有仍按 `192.168.8.x` 配置的设备自然找不到网关，旧地址也无法访问。

用以下方法确认实际地址：

1. 保持电脑 WiFi 连手机热点，用网线把电脑接到主路由 LAN 口。
2. 尝试新网段地址：

   ```bash
   bash scripts/emergency-router-access.sh eno1 192.168.8.1
   ```

3. 如果仍无响应，查看电脑邻居表：

   ```bash
   ip neigh show dev eno1
   ```

   如果看到某个同网段地址对应主路由 MAC，可把脚本参数换成该地址。
4. 主路由恢复访问后，先打开主路由 DHCP，让全家先恢复上网。

具体触发机制没有经过日志确认。WAN/LAN 网段冲突保护可能让路由器主动换网段，但旧地址失效本身不能证明就是这个原因。后来设备重置/重配后当前已恢复为 `192.168.8.0/24`。因此不要假设地址永久固定：先按实际可达地址恢复管理，再同步 NanoPi。

### 情况 C：只是 OpenClash/代理坏了，NanoPi 还能 SSH

```sh
ssh root@192.168.8.250
/etc/init.d/openclash stop
```

停止 OpenClash 会恢复 dnsmasq 的普通上游 DNS。若仍异常：

```sh
uci set openclash.config.enable='0'
uci commit openclash
reboot
```

主路由 DHCP 仍关闭时，NanoPi 的 DHCP 通常仍可继续分配地址，只是不走代理。详细检查与回滚见 [docs/recovery.md](docs/recovery.md)。

### 情况 D：关闭本机 Clash 后电脑彻底断网

这不是旁路由坏了，而是 GNOME Shell、Codex、WPS 等已运行进程仍继承旧环境变量 `http_proxy=http://127.0.0.1:7897`。最稳妥处理：

1. 退出 Clash Verge，不允许其开机自启。
2. 清除 systemd 用户管理器里的代理变量：

   ```bash
   systemctl --user unset-environment \
     http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
   ```

3. 重启电脑或注销重新登录，让 GNOME Shell 等进程丢掉旧环境。
4. Firefox 如需强制直连，可在对应 profile 的 `user.js` 写入：

   ```js
   user_pref("network.proxy.type", 0);
   ```

5. 使用 `curl --noproxy '*'`、`dig` 或 HTTPS 测试网络。OpenClash Fake-IP 模式下 `ping 域名` 失败不一定代表断网。

## 最终网络结构

```text
                    ISP / 上行
                         │
                 ┌───────┴────────┐
                 │ 主路由 8.1     │  WiFi + LAN 交换 + 上网出口
                 │ DHCP 正常关闭  │
                 └───────┬────────┘
                         │ LAN
                 ┌───────┴────────┐
                 │ NanoPi 8.250  │  eth0 单网口，FriendlyWrt
                 │ DHCP 唯一服务  │  下发网关/DNS = 8.250
                 │ OpenClash     │  Redir/TProxy + Fake-IP
                 └───────┬────────┘
                         │ 唯一上游网关/DNS
               主路由 8.1  ──► ISP

客户端：8.100～8.249
网关/DNS：8.250
```

主路由也可以是“蜂窝 WAN + 普通路由/NAT”的 CPE。关键不是让 CPE 先领取一个地址再向下分发，而是让下游客户端与 NanoPi 处在 CPE LAN 的同一个二层广播域，并在 CPE DHCP 关闭时由 NanoPi 直接应答每台客户端。最终复查时，NanoPi 日志已记录多台客户端的 Discover/Offer/Request/Ack，租约文件有 4 台客户端的动态租约，上游 `.1` 也可达。精确 `ignore` 是对 CPE 自身的保护，不是客户端获得地址的原因。精简结论和脚本见 [LESSONS.md](LESSONS.md)。

这是“所有设备全自动走旁路由并由 OpenClash 规则分流”的方案。它有一个明确的单点故障：**NanoPi 是唯一 DHCP**。因此必须掌握上面的应急恢复流程，并建议先打开主路由 DHCP 再维护 NanoPi。

如果更看重无人值守的稳定性，可改为主路由 DHCP 常开，只给明确需要代理的设备手动设置网关/DNS 为 NanoPi。两种方案的取舍见 [docs/network.md](docs/network.md)。

## 硬件与固件结论

- 硬件：FriendlyElec NanoPi NEO3 Plus，1GB 内存，RK3528A，4×Cortex-A53，单千兆网口，无板载 WiFi。
- 官方 OpenWrt：在本次核对时，openwrt.org 的 `rockchip/armv8` 稳定版和快照、以及检查过的旧稳定分支均没有 NanoPi NEO3 Plus 镜像。不要把 R2S/R4S 等近似型号镜像刷入。
- 实际使用：FriendlyElec 官方发布的 **FriendlyWrt 25.12**，底层报告为 OpenWrt 25.12.5，Linux 6.1.141，`friendlyelec,nanopi-neo3-plus`。它是厂商基于 OpenWrt 的构建，不等同于 openwrt.org 原版。
- 使用的官方资产：`R28S-Zero2-NEO3Plus-Series-FriendlyWrt-25.12.img.gz`，来自 FriendlyElec `Actions-FriendlyWrt` 的 `FriendlyWrt-2026-10-13` 发布。
- 压缩镜像 SHA-256：`0724d870ff5750d99093d535f8386ea24b22bc5567e9ef7c17ad034bbb829cac`
- 解压后大小：`3,584,000,000` 字节。
- 写入 16GB 卡后完整回读 SHA-256：`282f22f19474af62015d674d26c79d18fa4afe7caffb59a7640c81ea3c540238`，与解压镜像一致。

刷机过程、读卡器问题和 128GB SDXC 识别经验见 [docs/hardware-and-flashing.md](docs/hardware-and-flashing.md)。

### 5G CPE

- 本项目配套 CPE 的管理接口报告型号 **H153-381 / 5G CPE 5s**，硬件版本 `WL1H153M Ver.B`，软件 `4.0.0.5(H6623SP2C233)`，WebUI `4.0.0.5(W2SP11C233)`。
- 蜂窝工作模式字段为 `NR-5GC`；管理接口报告两个启用 radio：2.4GHz 支持到 `ax`，5GHz 支持到 `ac/ax`。更底层的 SoC、内存、射频芯片、频段和理论速率未由接口提供，不做猜测。
- 完整实测字段、来源边界与桥模式注意项见 [docs/cpe-h153-381.md](docs/cpe-h153-381.md)。

## 已部署的软件与关键配置

### FriendlyWrt 25.12.5

- 单网口 `eth0` 直接作为 LAN，不创建 `br-lan` 网桥。OpenClash 文档也建议无 WLAN 的单网口旁路由关闭 LAN 桥接。
- 静态地址示例：`192.168.8.250/24`
- 上游网关与 DNS：`192.168.8.1`
- DHCPv4：`192.168.8.100～249`
- DHCP option 3（网关）：`192.168.8.250`
- DHCP option 6（DNS）：`192.168.8.250`
- DHCPv6、RA、NDP、LAN IPv6 全部关闭。
- 防火墙 LAN：IPv4 Masquerading + MSS clamping。
- 首次启动会初始化脚本并重启若干服务，等待约 30～60 秒再让客户端重连。

网络迁移脚本：

```sh
scp scripts/migrate-nanopi-subnet.sh root@192.168.8.250:/tmp/
ssh root@192.168.8.250 'sh /tmp/migrate-nanopi-subnet.sh 192.168.8.250 192.168.8.1 reboot'
```

脚本先备份 `/etc/config`，再改 UCI、运行 `fw4 check`，最后可选重启。详见 [docs/network.md](docs/network.md)。

### OpenClash

- `luci-app-openclash` v0.48.002，OpenWrt 25.12 `apk` 包。
- 官方 Mihomo Meta ARM64 核心最终升级到 `v1.19.35`。
- 工作模式：`rule`、`fake-ip`、Dnsmasq 重定向、IPv4、UDP 代理。
- 订阅只保存在设备本地，未提交到本仓库。

策略组最终目标：

| 策略组/规则目标 | 选择 | 结果 |
|---|---|---|
| `⚡️ 代理` | `🔄 自动` | URLTest 动态最低延迟 |
| `📺 流媒体` | `⚡️ 代理` | 流媒体也经自动最低延迟 |
| `🤖 AI 服务` | `⚡️ 代理` | 同上 |
| `其他（默认）` | `⚡️ 代理` | 未命中规则的海外流量代理，减少 DNS 失败 |
| `🍎 苹果服务` | `✅ 直连` | 保留苹果直连 |
| 国内规则 | `DIRECT` | 百度等国内流量直连 |

URLTest 关键参数：

```yaml
type: url-test
url: https://www.gstatic.com/generate_204
interval: 30
tolerance: 0
lazy: false
```

同时做了以下修复：

- 从 URLTest 成员中移除“当前网址/剩余流量/套餐到期/流量重置”等状态伪节点。
- 关闭 OpenClash `stream_auto_select`（流媒体解锁自动改写策略组），否则它每 10 秒可能把 `📺 流媒体` 改回 `✅ 直连`。
- DNS 上游改为可达的 `223.5.5.5`、`119.29.29.29`、`114.114.114.114`；代理节点域名单独用 `proxy-server-nameserver` 解析。
- 移除 `DOMAIN-SUFFIX,safebrowsing.googleapis.com,DIRECT`，让 Play Protect/安装校验走代理。

完整原因、模板和验证方法见 [docs/openclash.md](docs/openclash.md)。

## 实际遇到的问题与经验

| 现象 | 根因 | 处理 |
|---|---|---|
| 读卡器插上主机“叮咚”但没有卷 | 只识别到读卡器，没有介质；旧 microSD 读卡器不识别 128GB SDXC | 换 16GB SDHC 验证；128GB 用支持 SDXC 的读卡器 |
| 首次直连电脑拿不到 `192.168.2.1` | 镜像默认把单网口 `eth0` 配成 WAN、把不存在的 `wlan0` 当 LAN | 接主路由让 WAN 取 DHCP，再 SSH 改为静态 LAN |
| OpenWrt 官方下载页没有 NEO3 Plus | 官方未支持该板 | 用 FriendlyElec 官方 FriendlyWrt，不刷近似型号 |
| 初期启用 OpenClash 后 YouTube 卡顿 | `📺 流媒体` 被看门狗自动改为直连；URLTest 又混入伪节点 | 关闭 `stream_auto_select`、清理伪节点、所有代理目标指向自动组 |
| 访问外网时通时断 | 节点寿命不稳定，亚洲 AnyTLS 曾整体在 TLS 握手阶段卡死 | URLTest 每 30 秒检测、严格零容差；不硬编码美西/亚洲 |
| 浏览器默认协议访问 YouTube 偶发 TLS 失败 | 客户端仍从主路由获得公网 IPv6，绕过只处理 IPv4 的 OpenClash | 主路由关闭 IPv6 总开关；客户端重连清掉旧 IPv6 |
| 关闭本机 Clash 后“全部断网” | 已运行的 GNOME/Codex 等进程继承失效的 `127.0.0.1:7897` 代理环境 | 清 systemd 环境并重启/注销；Firefox 强制 `network.proxy.type=0` |
| Play 商店一直“等待中” | 多个问题叠加：Fake-IP 下不能 ping 域名、旧 DNS DoH 超时、流媒体看门狗、IPv6、地区限制、Cronet 重定向后 0 字节超时 | ADB 实机检查；修复 DNS/规则/QUIC；区分真正下载流量；地区不可用需换区/换账号条件 |
| 2.4GHz 外网卡、5GHz 正常 | 2.4GHz 干扰/重传/低速率，加密代理对丢包更敏感 | 手机只连独立 5GHz SSID；2.4GHz 用 1/6/11、20MHz、WPA2-AES |
| 所有设备突然得不到 IP（历史事件） | 主路由 LAN 从 `8.1` 变为 `9.1`，且主路由 DHCP 已关闭，NanoPi 仍是旧网段 | 先电脑有线静态访问 `9.1` 打开主路由 DHCP；再把 NanoPi 临时迁到 `9.x`。当前设备已恢复 `8.x`，以现场实际网关为准 |
| CPE 下游设备不能自动取得旁路由地址，日志反复出现 `ignored` | 日志中的 `ignored` 可能只涉及 CPE 自身身份，规则名称不能当作 MAC 证据；还要确认客户端不是静态地址且与 NanoPi 同二层 | 用当前/出厂 MAC、ARP、实际日志交叉核对；只对确认过的 CPE 完整 MAC 做精确 `ignore`；保持 CPE DHCP 关闭，把 NanoPi 接到 CPE LAN 侧 |
| 电脑同时 WiFi+有线时不能上网 | 双默认路由，或本机 Clash 遗留代理 | 应急静态有线必须 `never-default`；退出本机 Clash 并重启 |

详细排障过程见 [docs/troubleshooting.md](docs/troubleshooting.md)，Android/ADB 调试见 [docs/play-store-adb.md](docs/play-store-adb.md)。

## 仓库脚本

### `scripts/emergency-router-access.sh`

在电脑上运行，给连接主路由 LAN 的有线网卡配置临时静态 IP，同时保留 WiFi 的默认路由，用于访问主路由管理页并重新打开 DHCP。

```bash
bash scripts/emergency-router-access.sh [网卡] [主路由IP]
```

### `scripts/migrate-nanopi-subnet.sh`

在 NanoPi 上以 root 运行。备份配置，修改 LAN 静态地址、上游网关、DNS 和 DHCP 下发参数，执行 `fw4 check`，可选重启。

```bash
sh scripts/migrate-nanopi-subnet.sh <新地址> <网关> [reboot]
```

### `scripts/verify-bypass.sh`

在 Linux 客户端运行，检查默认网关、NanoPi 管理页、DNS，以及直连/代理目标是否可达。

```bash
bash scripts/verify-bypass.sh [NanoPi地址]
```

### `scripts/openwrt-dhcp-guard.sh`

在 NanoPi 上以 root 运行，用来列出、增加或删除精确的 DHCP `ignore` 主机规则。`add` 会先备份 `/etc/config/dhcp`，提交后重启 dnsmasq，并检查生成配置和语法；它不修改地址池或 option 3/6。

```sh
sh scripts/openwrt-dhcp-guard.sh list
sh scripts/openwrt-dhcp-guard.sh add <已确认的CPE完整MAC> cpe-lan-mac-ignore
sh scripts/openwrt-dhcp-guard.sh remove <不再需要忽略的MAC>
```

### `scripts/openwrt-dhcp-doctor.sh`

在 NanoPi 上只读收集 DHCP 证据：接口与路由、UCI、生成配置、UDP/67、租约、邻居和最近的 Discover/Offer/Request/Ack 日志。

```sh
sh scripts/openwrt-dhcp-doctor.sh > /tmp/dhcp-report.txt
```

## 快速验收清单

- [ ] 主路由实际 LAN 地址已确认，不是想当然的旧地址。
- [ ] 主路由为 CPE 时，已确认其实测当前/出厂 MAC；忽略规则只精确匹配确认过的 CPE 自身 MAC。
- [ ] 主路由 DHCP 与 NanoPi DHCP 没有同时长期开启。
- [ ] NanoPi 地址、网关、DNS、DHCP option 3/6 都指向同一新网段。
- [ ] `http://NanoPi地址/` 可打开 LuCI。
- [ ] OpenClash 服务运行且已设开机自启。
- [ ] `⚡️ 代理` 指向 URLTest，`📺 流媒体`、`🤖 AI 服务` 指向 `⚡️ 代理`。
- [ ] `stream_auto_select=0`，等待超过 10 秒策略组未再被改写。
- [ ] 客户端 DHCP 租约的网关和 DNS 都是 NanoPi 地址。
- [ ] 国内站点直连可用，Google/YouTube 通过代理可用。
- [ ] 客户端没有公网 IPv6、没有同时运行本机 Clash。
- [ ] 已保存 `openwrt-config-before-*.tar.gz` 备份，并知道应急访问主路由的办法。

## 仓库文档

- [docs/recovery.md](docs/recovery.md)：**重点：故障恢复手册**
- [docs/hardware-and-flashing.md](docs/hardware-and-flashing.md)：硬件、固件、SD 卡与刷写
- [docs/network.md](docs/network.md)：旁路由架构、子网迁移、IPv6、DHCP 取舍
- [LESSONS.md](LESSONS.md)：**精简经验总结、证据边界、最短排查流程**
- [docs/cpe-h153-381.md](docs/cpe-h153-381.md)：配套 5G CPE 5s（H153-381）实测档案与未确认项
- [docs/openclash.md](docs/openclash.md)：OpenClash 安装、DNS、URLTest、规则组
- [docs/troubleshooting.md](docs/troubleshooting.md)：问题现象、根因和修复
- [docs/play-store-adb.md](docs/play-store-adb.md)：ADB 无线调试与 Play 商店定位

## 已验证的软件校验信息

| 文件 | SHA-256 |
|---|---|
| FriendlyWrt 25.12 系列 SD 镜像（压缩） | `0724d870ff5750d99093d535f8386ea24b22bc5567e9ef7c17ad034bbb829cac` |
| FriendlyWrt 写入内容（解压后回读） | `282f22f19474af62015d674d26c79d18fa4afe7caffb59a7640c81ea3c540238` |
| `luci-app-openclash-0.48.002.apk` | `f7ebbd43f9be15c5e6df26e5d0c03d50d0bb8f7fa4cc0d2c2bf048b08c0b155b` |
| OpenClash 自带 `clash-linux-arm64.tar.gz` | `aae510c46001b8784b1480be94c3c740db9b387e5419604abaafa4189cd99c6d` |
| Mihomo `mihomo-linux-arm64-v1.19.35.gz` | `c905e5b269be631c0b0335ea23e26693d168f01ffc6bedcd818f6e7fa86fcf94` |

下载来源变更后请重新核对官方发布页和校验值，不要盲信固定 URL。

## 仍需注意

- 本仓库没有分发任何代理订阅或节点配置；OpenClash 示例需使用你自己的合法订阅。
- 节点可用性、地区限制和流媒体解锁能力由服务商决定，旁路由只能正确测速与切换，不能修复上游线路。
- Play 商店“等待中”在本项目排查中确认同时存在网络问题和应用地区限制；不是所有问题都能靠代理修复。
- 主路由型号不同，管理页位置和 DHCP 选项不同。如果你的主路由支持自定义 DHCP option 3/6，可进一步研究更灵活的部署，但本实践中的主路由只提供手动 DNS，故采用 NanoPi 独立 DHCP。

