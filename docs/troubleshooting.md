# 故障排查记录

按现象记录实际证据、根因和修复。紧急操作先看 [recovery.md](recovery.md)。

## 1. USB 读卡器“叮咚”识别但容量为 0

现象：

```text
lsusb: Super Top microSD card reader (SY-T18)
lsblk: sda 0B disk usb RO RM
lsblk: 没有 sda1 卷
```

内核：

```text
usb-storage ... USB Mass Storage device detected
scsi ... Direct-Access Mass Storage Device
sd ... [sda] Media removed, stopped polling
sd ... [sda] Attached SCSI removable disk
```

判断：

- USB 读卡器控制芯片已枚举；
- `usb-storage`/`sd` 驱动已绑定；
- 不是缺驱动；
- 读卡器没有检测到存储介质。

处理：

- 检查卡是否插到底、方向是否正确；
- 确认是 microSD 而非尺寸不匹配的标准 SD；
- 老 microSD 读卡器可能不支持 128GB SDXC，只支持 SD/SDHC≤32GB；
- 换 16GB SDHC 后成功识别，证明主机驱动正常；
- 128GB 卡使用明确支持 SDXC 的读卡器。

## 2. 首次启动直连电脑没有 `192.168.2.1`

现象：

- 网线协商 `1000Mb/s Full`；
- 电脑 DHCP 45 秒拿不到地址；
- `192.168.2.1` ARP FAILED；
- SYS 红灯闪，系统实际已启动。

根因：镜像板级配置把 `eth0` 设为 WAN DHCP 客户端，把不存在的 `wlan0` 设为 LAN `192.168.2.1`。NEO3 Plus 无板载 WiFi。

处理：接主路由 LAN，让它作为客户端获得一个主路由 DHCP 临时地址（示例 `192.168.9.108`）；再用 SSH 把配置改为单网口 LAN。之后迁移到正式静态地址。

## 3. 本机 Clash 导致访问 `192.168.8.1` 出现 502

现象：

- 浏览器访问主路由报 `502 Bad Gateway`；
- 直接访问主路由 200；
- Clash Verge 监听 `127.0.0.1:7897`；
- 强制经本地代理访问 `192.168.8.1` 或 `192.168.8.250` 均返回空 502。

根因：Clash Verge 处于 `global` 模式，把局域网地址也送往远程节点，远程自然无法访问你家 LAN。

处理：

- Clash Verge 改为规则模式，配置里已有 `10/8`、`172.16/12`、`192.168/16 -> DIRECT`；
- 或 Firefox 明确配置 LAN 例外/不使用代理；
- 更长期：NAS/旁路由接管代理后，退出本机 Clash，避免双层代理。

## 4. 关闭本机 Clash 后“彻底断网”

表面现象：

- 浏览器“代理服务器拒绝连接”；
- Codex“正在重新连接”；
- 用户 `ping` 域名失败。

但控制实验证明 Clash 停止时系统网络正常：

```text
default via 192.168.8.250 dev wlan0
DNS 192.168.8.250 -> www.bing.com = 198.18.0.28
curl --noproxy '*' https://www.baidu.com/ -> 200
curl --noproxy '*' https://www.bing.com/ -> 200
curl --noproxy '*' https://www.google.com/generate_204 -> 204
socket 223.5.5.5:443 -> OK
```

真正原因：

- `systemctl --user show-environment` 仍有 `http_proxy/https_proxy=127.0.0.1:7897`；
- 已运行的 GNOME Shell、gnome-session、Codex、WPS 等进程继承旧环境；
- 仅 unset systemd 用户环境不会更新这些已运行进程；
- Firefox 默认可能使用环境/系统代理；
- ping 域名受 Fake-IP ICMP reject 影响，是无效判断方法。

处理：

1. 退出 Clash Verge 并关闭自启；
2. `systemctl --user unset-environment ...`；
3. 重启电脑/注销重新登录；
4. Firefox `user.js` 写 `user_pref("network.proxy.type", 0);`；
5. 清除 Firefox profile 旧 `lock/.parentlock`（仅确认无 Firefox 进程时）；
6. 用 `curl --noproxy '*'`、HTTPS、`dig` 验证，不用 `ping 域名`。

## 5. 本机 Clash 与旁路由双层代理

现象：

- 机器已把 NanoPi 当默认网关；
- 本机 Clash 仍运行并设置全局/规则代理；
- NanoPi 日志看到本机 Clash 连接其代理节点域名；
- 出现节点域名解析超时、速度变慢、连接不稳。

根因：本机 Clash 先代理一次，其到上游节点的连接又经 NanoPi OpenClash，形成双层。

处理：旁路由接管后退出本机 Clash。若必须本机调试，临时旁路 NanoPi。

## 6. OpenClash：YouTube 视频经常不加载

日志证据：

```text
[TCP] ... --> redirector.googlevideo.com:443 error: dns resolve failed
[TCP] ... --> rr...googlevideo.com:443 error: dns resolve failed
```

同时策略 API：

```text
⚡️ 代理 => 🔄 自动
🔄 自动 => 美西 - 直连4/5...
📺 流媒体 => ✅ 直连   ← 异常
```

根因叠加：

1. `📺 流媒体` 被设为直连，`googlevideo.com` 在 Fake-IP 模式进入 DIRECT，需要本地真实解析；
2. DNS 含直连不可达的 DoH/国外 DNS，解析超时；
3. OpenClash `stream_auto_select` 看门狗每 10 秒做解锁测试并擅自改策略组；
4. URLTest 混入状态伪节点；
5. 某些美西/中转节点本身会失效。

修复：

- `stream_auto_select=0`；
- `📺 流媒体`、`🤖 AI 服务` 指向 `⚡️ 代理`；
- `⚡️ 代理` 指向 `🔄 自动`；
- URLTest `interval=30`、`tolerance=0`、`lazy=false`、HTTPS 测试；
- 移除状态伪节点；
- DNS 改为可达国内 UDP；
- 清理 `safebrowsing.googleapis.com -> DIRECT`；
- 未命中规则默认走代理。

结果：

```text
baidu.com -> DIRECT
google.com -> ⚡️ 代理[节点]
youtube.com -> 📺 流媒体[节点]
redirector.googlevideo.com -> 📺 流媒体[节点]
```

修复后连续 5 次 YouTube 主站 200，视频重定向域 204。节点自身突然失效时仍可能短暂失败，30 秒健康检查用于降低恢复时间。

## 7. 亚洲节点全部不可用，但美西直连可用

现象：

- 用户偏好日本/香港/新加坡低延迟；
- API 测速所有 AnyTLS 中转节点 `alive=false, delay=0`；
- 美西 Shadowsocks 节点仍可用但延迟约 0.9～1.5 秒；
- 数小时后亚洲节点恢复，自动组重新选中日本节点。

诊断：

- AnyTLS 配置字段与本机可用 Clash Verge 完全一致；
- NanoPi TCP 能连到节点端口；
- 但 TLS 握手长时间没有 ServerHello，最后超时；
- 升级核心到正式版仍无改善；
- 说明是服务端/线路阶段性故障，不是本地字段错误。

经验：

- 不要因为一次故障硬编码“永远美西”；
- 保留所有真实亚洲节点在 URLTest，恢复后自动选低延迟；
- 日志里保存实际节点，便于关联上游故障；
- 如果服务商长期不可用，只能换服务。

## 8. Fake-IP 下 `ping` 失败

OpenClash Fake-IP：

```text
www.bing.com -> 198.18.0.28
www.baidu.com -> 198.18.0.x
```

配置对 `198.18.0.0/16` 的 ICMP 做 reject。因此：

```bash
ping www.google.com        # 失败不代表不能上网
curl -I https://www.google.com/generate_204   # 应成功
ping 223.5.5.5             # 测公网 IP，不测域名解析
```

不要用 Fake-IP 域名的 ping 判断旁路由死活。

## 9. IPv6 绕过导致偶发 TLS 中断

症状：

- 电脑有 `2409:.../64` 公网 IPv6 与 `default via fe80:: proto ra`；
- `DNS Servers: 192.168.8.250 fe80::`；
- `curl https://www.youtube.com/...` 默认协议 TLS EOF；
- 强制 `curl -4` 正常。

处理：

- 主路由 IPv6 总开关关闭；
- 手机忘记 WiFi 重连/重启；
- Linux 对 WiFi 连接 `ipv6.method disabled`；
- 处理后在 `ip -6 addr` 中不应再有公网 IPv6 和 RA 默认路由。

## 10. 2.4GHz 不顺、5GHz 正常

同一旁路由和代理配置下：

- 5GHz：5180MHz、信道 36、80MHz、802.11ax、链路 1Gbps 级、RSSI -40 dBm 左右，YouTube 正常；
- 2.4GHz：只有 20/40MHz，易受邻居 WiFi、蓝牙、微波炉、USB3 干扰，重传和抖动大，加密代理/QUIC 更敏感。

处理：

- 2.4G 与 5G SSID 分开；
- 手机“忘记”2.4G，只连 5G；
- 关闭双频合一/智能切换；
- 必须用 2.4G 时选 1/6/11、20MHz、WPA2-AES/WPA3，不要 TKIP/WEP；
- 注意 2.4GHz 下大文件、视频、Play 下载可能仍较慢。

## 11. 主路由从 `8.1` 自动变 `9.1`，全屋得不到 IP

现象：

- 旧 `192.168.8.1` 不可达；
- 主路由 WiFi 仍在发射；
- 有线口接主路由，主机静态配置 `192.168.8.222/24` 时邻居表却出现 `192.168.9.1 lladdr <主路由MAC>`；
- 浏览器访问 `http://192.168.9.1` 返回 200。

根因：

- 主路由 LAN 自动改了网段（常见为 WAN/LAN 冲突保护）；
- 同时主路由 DHCP 被关闭；
- NanoPi 仍静态 `192.168.8.250`；
- 全屋没有与客户端同网段的 DHCP。

恢复：

1. 电脑有线口临时设 `192.168.9.222/24`，不设默认网关，WiFi 保留用于通信；
2. 访问 `192.168.9.1`，打开主路由 DHCP，恢复普通上网；
3. 把 NanoPi 迁移到 `192.168.9.250`；
4. 确认 NanoPi DHCP option 3/6 指到 `.250`；
5. 关闭主路由 DHCP，客户端重连获取新租约。

## 12. DHCP 只有一个服务器时的运维风险

主路由 DHCP 关闭后，NanoPi 成为单点。NanoPi 断电、坏卡、重启、网段错位时，新设备无法获得 IP。必须有 [recovery.md](recovery.md) 的应急路径。

主路由 LAN 灯、NanoPi SYS 灯闪只说明供电/链路/系统活动，不等于 DHCP 能跨主路由工作。应检查：

```text
主路由侧：主路由实际 LAN IP、DHCP 开关、WAN 状态
链路侧：网线、LAN 口、协商速率、ARP 邻居
NanoPi侧：eth0 地址、default route、dnsmasq UDP/67、防火墙 input_lan
客户端侧：租约网关/DNS 是否 .250
```

## 13. CPE 下游设备拿不到 NanoPi 的 DHCP 地址

现象：

- NanoPi 的 dnsmasq 在运行，UDP/67 正常，地址池和 option 3/6 已配置；
- 日志反复出现同一 MAC 的 `DHCPDISCOVER ... ignored`；
- CPE 下的客户端没有自动获得 NanoPi 地址池中的地址；
- CPE 自己的地址、下游客户端地址和手工静态地址很容易混在一起。

容易走错的方向：

- 看到规则名 `cpe-self-ignore`，就认定被忽略的 MAC 一定是 CPE 当前 LAN MAC，直接删除规则；
- 认为 CPE 必须先取得一个 DHCP 地址，才能给下面分发；
- 直接把蜂窝桥模式或有线桥模式当成“按端口过滤 DHCP”的开关。

实际根因由两部分组成：

1. **二层位置和 DHCP 角色没有理顺。** 该 CPE 当时是“蜂窝 WAN + 普通路由/NAT”，自身 DHCP 已关闭。要让下游客户端从 NanoPi 拿地址，NanoPi 必须和它们处于 CPE LAN/WiFi 的同一个广播域，由 NanoPi 直接应答每台设备；CPE 不需要先领租约。
2. **MAC 身份判断错误。** CPE 管理接口的 `factorymac/currentmac` 和 LAN 地址 ARP 都报告 `42:59:5E:C4:AC:C0`，原规则却只忽略 `10:E8:40:E2:AC:C4`。后者使用 CPE 的厂商 OUI，是另一个内部网络身份；而前者还曾从 NanoPi 收到过 `.157` 的 Offer。原规则可能仍在保护硬件身份，不能凭名称删除。

处理：

1. 先看 CPE 管理状态，确认当前 WAN、是否 NAT、桥模式是否关闭以及 CPE DHCP 开关；只读检查，不先切模式。
2. 用 CPE 当前/出厂 MAC、ARP、NanoPi 邻居和 dnsmasq 日志交叉确认 CPE 自身身份。
3. 保留原精确 `ignore`，另加 CPE 实际当前 MAC 的精确 `ignore`。不要忽略整个 OUI，因为下游设备可能来自同一厂商。
4. NanoPi 保持选项：地址池、option 3/6 为 NanoPi、CPE DHCP 关闭。
5. 备份 `/etc/config/dhcp`，提交 UCI 后重启 dnsmasq，检查生成配置、语法和 UDP/67。
6. 把 NanoPi 接到 CPE LAN 侧，让下游设备改为自动获取。静态 `.22/.99` 之类地址不会发出 DHCPDISCOVER，必须先忘记网络或改回 DHCP。
7. 先确认客户端获得 `.100–.249` 的地址及正确网关/DNS；外网是否通再单独查 NanoPi 到 CPE `.1`、DNS 和 OpenClash。

该 CPE 的桥模式页面还明确提示：蜂窝桥模式同一时间只支持一个接入设备上网、WLAN 仅供管理；有线桥模式仅支持有线网络并要求上游管理地址不与 `.1` 冲突；切换会断网重连并禁用部分路由功能。正常 NAT 模式已经能配合旁路由，不应先切桥模式。

完整复盘、实际 UCI 和单网口分阶段调试方法见 [cpe-lan-dhcp.md](cpe-lan-dhcp.md)。

## 14. 常用诊断命令

```bash
# 客户端
ip -4 addr
ip route
resolvectl status
ip neigh
curl --noproxy '*' -4 -I https://www.baidu.com/
curl --noproxy '*' -4 -I https://www.google.com/generate_204

# NanoPi
date
uptime
ip -4 addr
ip route
uci show network
uci show dhcp.lan
free -h
df -h
logread | tail -n 100
logread | grep -Ei 'dnsmasq-dhcp|DHCP(DISCOVER|OFFER|REQUEST|ACK|NAK)' | tail -n 120
cat /tmp/dhcp.leases
tail -n 100 /tmp/openclash.log
netstat -lnup | grep ':67 '
nft list ruleset | head
```

