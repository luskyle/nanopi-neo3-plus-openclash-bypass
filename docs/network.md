# 旁路由网络设计与迁移

## 1. 为什么采用单臂旁路由

主路由继续负责宽带接入、WiFi 和 LAN 交换；NanoPi 只有一个网口，既作为客户端的默认网关/DNS，又通过同一个网口把需要直连的流量送回主路由。

```text
客户端 ──► NanoPi(9.250) ──规则命中原代理──► 代理节点
                  │
                  └─DIRECT/未命中代理规则──► 主路由(9.1) ──► 公网
```

NanoPi 的 LAN 防火墙必须开启 IPv4 Masquerading。否则客户端把 NanoPi 当网关发出的包，其源地址仍是客户端地址；主路由可能直接把回包发给客户端，造成非对称路由、断流或无法建立连接。

本项目同时在 LAN zone 开启：

```text
IPv4 masquerading = 1
MSS clamping = 1
```

## 2. 最终参数

经历主路由 LAN 网段变化后，使用 `192.168.9.0/24`：

| 项目 | 值 |
|---|---|
| 主路由 LAN | `192.168.9.1/24` |
| NanoPi LAN | `192.168.9.250/24` |
| NanoPi 上游网关 | `192.168.9.1` |
| NanoPi 上游 DNS | `192.168.9.1` |
| DHCP 地址池 | `192.168.9.100～192.168.9.249` |
| DHCP option 3 | `192.168.9.250` |
| DHCP option 6 | `192.168.9.250` |
| DHCPv6/RA/NDP | disabled |
| LAN IPv6 | off |

OpenWrt UCI 目标状态：

```sh
network.lan.device='eth0'
network.lan.proto='static'
network.lan.ipaddr='192.168.9.250'
network.lan.netmask='255.255.255.0'
network.lan.gateway='192.168.9.1'
network.lan.dns='192.168.9.1'
network.lan.ipv6='0'
network.lan.delegate='0'

dhcp.lan.interface='lan'
dhcp.lan.start='100'
dhcp.lan.limit='150'
dhcp.lan.leasetime='12h'
dhcp.lan.dhcpv4='server'
dhcp.lan.dhcpv6='disabled'
dhcp.lan.ra='disabled'
dhcp.lan.ndp='disabled'
dhcp.lan.dhcp_option='3,192.168.9.250' '6,192.168.9.250'
```

注意：OpenWrt 的 DHCP option 3/6 必须显式指向 `.250`。仅设置 LAN 自己的上游网关为 `.1` 不一定保证 dnsmasq 下发的默认网关符合旁路由预期，显式 `dhcp_option` 最清楚。

## 3. UCI 修改步骤

在 NanoPi 上：

```sh
uci set network.lan.device='eth0'
uci set network.lan.proto='static'
uci set network.lan.ipaddr='192.168.9.250'
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway='192.168.9.1'
uci set network.lan.dns='192.168.9.1'
uci set network.lan.ipv6='0'
uci set network.lan.delegate='0'
uci commit network

uci set dhcp.lan.dhcpv4='server'
uci -q delete dhcp.lan.ignore
uci -q delete dhcp.lan.dhcp_option
uci add_list dhcp.lan.dhcp_option='3,192.168.9.250'
uci add_list dhcp.lan.dhcp_option='6,192.168.9.250'
uci set dhcp.lan.start='100'
uci set dhcp.lan.limit='150'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.ndp='disabled'
uci commit dhcp
```

脚本 `scripts/migrate-nanopi-subnet.sh` 自动执行同样的修改，并先备份。

验证生成配置：

```sh
grep -E '^dhcp-range|^dhcp-option' /tmp/etc/dnsmasq.conf.*
netstat -lnup | grep ':67 '
```

预期：

```text
dhcp-range=set:lan,192.168.9.100,192.168.9.249,255.255.255.0,12h
dhcp-option=lan,3,192.168.9.250
dhcp-option=lan,6,192.168.9.250
udp ... 0.0.0.0:67 ... dnsmasq
```

## 4. 防火墙

OpenWrt 25.12 使用 fw4/nftables。可用：

```sh
fw4 check
nft list ruleset | grep -E 'masquerade|input_lan|forward_lan'
```

确认 LAN zone：

```sh
uci show firewall.@zone[0]
```

应包含：

```text
name='lan'
network='lan'
input='ACCEPT'
output='ACCEPT'
forward='ACCEPT'
masq='1'
mtu_fix='1'
```

## 5. 为什么关闭主路由 DHCP

主路由管理页只提供：

- 固定 LAN IP/掩码
- DHCP 开关
- DHCP 地址池
- 手动 DNS

它没有自定义 DHCP option 3（默认网关）的入口。要让客户端自动把所有流量送到 NanoPi，只能让 NanoPi 成为 DHCP 服务器，并关闭主路由 DHCP。

如果主路由支持自定义 DHCP 网关和 DNS，可以让主路由 DHCP 常开并下发 `.250`。注意：这仍然依赖 NanoPi 在线；NanoPi 离线时客户端默认网关不可达，依然不能上网，只是 WiFi 关联不会丢。

### 5.1 主路由是蜂窝 CPE 时

“主路由”也可以是蜂窝 CPE。只要它仍处于普通路由/NAT 模式，蜂窝网络作为 WAN，LAN 口和 WiFi 作为下游接入，同样可以由 NanoPi 做唯一 DHCP。

这里不需要 CPE 自己先取得 NanoPi 的租约，再“把地址分给下面”：

- NanoPi 接到 CPE 的 LAN 侧后，下游客户端和 NanoPi 位于同一个二层广播域；
- 每台客户端各自把 DHCPDISCOVER 广播到 NanoPi，NanoPi 直接发租约；
- 客户端使用 option 3/6 下发的 NanoPi 地址，NanoPi 再把转发流量交给 CPE LAN 地址做 NAT；
- CPE 的 DHCP 必须关闭，避免两个服务器抢答；
- NanoPi 的 `ignore` 规则只用于保护 CPE 自己的精确 MAC，避免 CPE 接受旁路由租约而改变管理地址。

实测中曾发现“规则名称指向的 CPE MAC”和 CPE 管理接口报告的当前/出厂 MAC 并不是同一个网络身份。应在 CPE 管理页、ARP 和实际 DHCP 日志之间交叉确认，只忽略确认过的完整 MAC，不要按规则名猜测，也不要忽略整个厂商 OUI。

完整证据、桥模式取舍和单网口条件下的分阶段调试方法见 [cpe-lan-dhcp.md](cpe-lan-dhcp.md)。

## 6. 全自动与稳定性的取舍

### 方案 A：NanoPi 唯一 DHCP（全自动）

优点：

- 所有设备零配置，自动使用 OpenClash 规则分流。
- 手机、平板新连 WiFi 即生效。

缺点：

- NanoPi 是 DHCP 单点。
- NanoPi 重启、断电、坏卡、网段错位时，新设备无法获得 IP。
- 需要主路由应急回退流程。

### 方案 B：主路由 DHCP 常开（稳定优先）

优点：

- 主路由 WiFi、DHCP、普通上网始终可用。
- NanoPi 故障不影响其他设备。

缺点：

- 普通设备默认网关是主路由，不经过 OpenClash。
- 需要代理的设备要手动把网关/DNS 指向 NanoPi。

对家庭网络，若无人值守可靠性优先，推荐方案 B；若明确需要所有设备自动，则使用方案 A 并准备 [recovery.md](recovery.md) 的应急流程。

## 7. IPv6：必须明确处理

NanoPi OpenClash 配置为 IPv4-only。若主路由仍广播公网 IPv6：

- 电脑/手机会获得 `2409:...` 等公网 IPv6 地址；
- 浏览器倾向优先 IPv6；
- 这部分流量绕过 NanoPi 和 OpenClash，直连被阻断的境外地址；
- 表现为页面偶发加载失败、TLS EOF、YouTube 卡顿，即使 IPv4 代理链正常。

实际在 Linux 主机看到：

```text
wlp1s0 UP 2409:xxxx/64 ... default via fe80:: dev wlp1s0 proto ra
resolvectl: DNS Servers: 192.168.9.250 fe80::
curl https://www.youtube.com/ => TLS connect error unexpected eof
curl -4 https://www.youtube.com/ => 200
```

处理：

1. 主路由关闭 IPv6 总开关（LAN/WAN）。
2. NanoPi 保持 LAN IPv6 off、DHCPv6/RA disabled。
3. 客户端断开 WiFi 再重连、重启手机，清除旧 IPv6 地址/默认路由。
4. Linux 主机可对特定连接禁用 IPv6：

```bash
nmcli connection modify <UUID> ipv6.method disabled
nmcli connection up <UUID>
ip -6 addr show
```

如果未来要让 IPv6 也走代理，需要重新设计 OpenClash IPv6/TProxy、防火墙、DNS AAAA 和节点 IPv6 支持，不是简单打开开关。

## 8. 主路由 LAN IP 自动变化

实际主路由从 `192.168.8.1` 自行变为 `192.168.9.1`：

- 相同 MAC、相同 WiFi SSID；
- 新地址 HTTP 返回 200；
- 原网段 ARP 失败；
- 旧 DHCP 关闭导致设备既没有新租约，也访问不了旧网关。

常见原因是 WAN 上游与 LAN 都使用 `192.168.8.0/24`，主路由启用网段冲突保护自动改 LAN。检查主路由 WAN 状态和系统日志可确认。不要强行改回发生冲突的旧网段；让 NanoPi 迁移到实际网段更稳妥。

## 9. 客户端租约刷新

修改 DHCP 后旧租约不会立即失效。需要：

- 手机/平板忘记网络重连或重启；
- Linux：

```bash
nmcli connection up <WiFi-UUID>
ip route
resolvectl status
```

- Windows：

```powershell
ipconfig /release
ipconfig /renew
ipconfig /all
```

确认默认网关与 DNS 均为 NanoPi 地址。

## 10. 验收

在 Linux 客户端：

```bash
bash scripts/verify-bypass.sh 192.168.9.250
```

手工检查：

```bash
ip route show default
resolvectl status
curl --noproxy '*' -4 -I https://www.baidu.com/
curl --noproxy '*' -4 -I https://www.google.com/generate_204
curl --noproxy '*' -4 -I https://www.youtube.com/
```

OpenClash 日志应出现目标策略组和实际节点，例如：

```text
[TCP] 客户端:端口 --> www.baidu.com:443 ... using DIRECT
[TCP] 客户端:端口 --> www.google.com:443 ... using ⚡️ 代理[节点]
```

