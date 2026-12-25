# CPE 下游设备由 NanoPi 直接分配地址：一次 DHCP 与 MAC 身份误判的复盘

这次故障的最终结果是：下游设备连接 CPE 的 WiFi 后，能够自动获得 NanoPi 分配的地址，网关和 DNS 都指向 NanoPi，旁路由方案正常工作。

故障发生时使用的是旧网段 `192.168.8.0/24`，后文保留当时的 `8.250/8.1` 便于对照日志；项目当前部署已迁移到 `192.168.9.250/9.1`，原理和操作步骤相同。

## 1. 表面现象与最初的误判

当时电脑通过网线直连 NanoPi，NanoPi 只有一个 `eth0`，配置为：

```text
NanoPi eth0       192.168.8.250/24
NanoPi 上游网关   192.168.8.1
DHCP 地址池       192.168.8.100～192.168.8.249
DHCP option 3/6   192.168.8.250
```

NanoPi 的 dnsmasq 在运行，UDP/67 监听正常，生成配置包含有效地址池，但日志显示：

```text
DHCPDISCOVER(eth0) 10:e8:40:e2:ac:c4 ignored
```

同一个 MAC 在约两分钟内重试了 28 次。旁路由里已有一条名字很像结论的规则：

```text
dhcp.@host[0].name='cpe-self-ignore'
dhcp.@host[0].mac='10:E8:40:E2:AC:C4'
dhcp.@host[0].ip='ignore'
```

看到规则名和 `ignored` 日志后，很容易直接得出“CPE 自己的 MAC 被忽略了，删掉规则即可”。但这样做有两个危险：

1. 一旦 CPE 的 WAN/自管理身份接受了租约，它可能改写自己的 LAN 地址或默认路由，导致正在使用的网段变化。
2. 规则名称是管理员起的，不是设备身份证明；日志里的请求也可能来自 CPE 的某个内部网络身份，而不能代表下游客户端的 MAC。

因此先保留了这条规则，继续采集证据。

## 2. 把 DHCP、二层链路和 NAT 分开看

### 2.1 NanoPi 的 DHCP 本身正常

实际日志还出现过另一次交互：

```text
DHCPDISCOVER(eth0) 42:59:5e:c4:ac:c0
DHCPOFFER(eth0) 192.168.8.157 42:59:5e:c4:ac:c0
```

说明 dnsmasq 能收到 Discover、能从地址池选地址并发出 Offer。当时没有看到任何 `DHCPREQUEST`/`DHCPACK`，`/tmp/dhcp.leases` 为空，所以准确表述是“发出过 Offer，没有成功写入租约”，不能把 Offer 当成客户端已经拿到地址。

### 2.2 暂时没有看到一个完整的客户端流程

空闲时租约为空并不自动说明 DHCP 坏了，原因可能是：

- 客户端仍是手工静态地址，不会发出 DHCPDISCOVER；
- 客户端和 DHCP 服务器不在同一个二层广播域；
- 请求到了，但服务器按某条规则拒绝；
- 服务换了网段，旧客户端仍保留旧租约。

这次 CPE 的主机列表后来证实，在线电脑和无线终端当时都填了静态地址。因此“主机列表有设备”不能证明这些设备走过 DHCP。

## 3. 进 CPE 读状态，而不是继续猜桥接模式

电脑改为直连 CPE 后，先确认 CPE 的管理地址和网页端口可达。该 CPE 的登录协议使用 SCRAM，不要通过反复猜密码尝试；拿到正确管理凭据后，只做 GET 查询。该设备型号为 `H153-381 / 5G CPE 5s`，管理界面提供了只读接口。

关键运行状态如下：

| 检查项 | 实测值 | 含义 |
|---|---|---|
| 当前 WAN | 蜂窝网络路径已连接；有线 WAN 路径未连接 | 上网出口是移动网络 |
| 桥模式 | `bridgemode=0` | 当前是普通路由/NAT 模式 |
| NAT | `NATEnable=1` | CPE 负责把 LAN 流量 NAT 到 WAN |
| CPE LAN DHCP | `DhcpStatus=0` | DHCP 服务器已关闭，不参与分配 |
| 存储的 DHCP 参数 | LAN `.1`，池 `.2–.254`，DNS `.250`，租期 86400 秒 | 只是保存的配置，服务关闭时不生效 |
| 静态绑定 | `FriendlyWrt` 的 MAC → `192.168.8.250` | CPE 曾给 NanoPi 预留地址 |
| 当前在线主机 | 电脑有线 LAN1、无线 5GHz 各一台，均为静态地址 | 没有终端从 CPE 获取动态租约 |

这些证据把问题从“CPE 为什么不分地址”改写成了两个更清楚的问题：

1. CPE 当前是普通 NAT 网关，下游 LAN/WiFi 需要由唯一在线的 DHCP 服务负责分配；CPE 的 DHCP 已经关闭。
2. NanoPi 的规则是否错误地忽略了一个实际客户端身份，以及 NanoPi 和待分配设备是否真的在同一个二层网络。

## 4. 修正 MAC 身份判断

CPE 管理接口返回的 `factorymac`、`currentmac` 以及 `192.168.8.1` 的 ARP 邻居都是：

```text
42:59:5E:C4:AC:C0
```

设备信息中的 `ManufacturerOUI` 是 `10E840`；原规则里的 `10:E8:40:E2:AC:C4` 使用这个厂商 OUI，但并不是当时 CPE 对 LAN/管理地址和 ARP 所报告的身份。之前给 `42:59:5E:C4:AC:C0` 发过 Offer 的“另一台设备”，实际上正是 CPE 当前/出厂 MAC。

更准确的结论是：

- “`cpe-self-ignore`”只是规则名称，不能据此认定被忽略的 MAC 就是当前 LAN 身份的 MAC。
- 同一台 CPE 可能在不同内部接口或不同阶段呈现不同的 MAC；原规则可能仍在保护某个厂商硬件身份，不应仅凭名称猜测后直接删除。
- 新增加的是对已由 CPE 管理接口、当前 MAC 和 ARP 三处交叉确认的精确 MAC 的忽略规则。

### 4.1 为什么不直接忽略整个厂商 OUI

不要使用“忽略 `10:E8:40:*`”这类宽规则。下游设备可能来自同一厂商，宽规则会把它们一起拒绝。应只忽略已经从设备管理页、当前接口、ARP 或抓包中确认的**完整 MAC**。

### 4.2 最终保留的两条精确规则

```text
dhcp.@host[0].name='cpe-self-ignore'
dhcp.@host[0].mac='10:E8:40:E2:AC:C4'
dhcp.@host[0].ip='ignore'

dhcp.@host[1].name='cpe-lan-mac-ignore'
dhcp.@host[1].mac='42:59:5E:C4:AC:C0'
dhcp.@host[1].ip='ignore'
```

下游客户端使用自己的 MAC，不受这两条精确规则影响。这里的 `ignore` 是对 CPE 自身地址的保护，不是下游设备能够取得地址的原因。

## 5. 真正让自动分配生效的条件

最终成功依赖三件事同时成立：

1. **CPE 保持普通路由/NAT 模式。** 蜂窝网络是 WAN；CPE 的 LAN 口和 WiFi 为下游提供局域网接入。CPE 自己保持 `192.168.8.1`，不需要领取 NanoPi 的租约。
2. **NanoPi 接到 CPE 的 LAN 侧。** 两者处于同一二层广播域，下游设备的 DHCP 广播才能直接到达 NanoPi。仅仅两台设备都能访问互联网，不代表它们在同一个广播域。
3. **只有 NanoPi 提供 DHCP。** CPE 的 DHCP 已关闭，NanoPi 是唯一服务器，不存在两个 DHCP 抢答。

实际地址与转发路径：

```text
CPE 蜂窝 WAN
      │ NAT
      ▼
CPE LAN/WiFi 二层网络（192.168.8.0/24）
      ├── 下游设备：直接向 NanoPi 请求地址
      └── NanoPi 192.168.8.250：唯一 DHCP、客户端网关、DNS
                    │
                    └── 默认网关 192.168.8.1，把转发流量交回 CPE
```

这里没有“CPE 先取得一个地址，再把地址池分给下面”的委派过程。每台下游设备独立发出 DHCP 请求，NanoPi 直接给每台设备租约；CPE 在数据面继续做 WAN NAT。

## 6. 实际改动

CPE 只进行了只读查询，没有切换桥模式、没有改 LAN、没有开启 CPE DHCP。

NanoPi 上执行的改动仅包括：

1. 备份 `/etc/config/dhcp` 到 `/root/dhcp.backup.<时间戳>`。
2. 保留原忽略规则，通过 UCI 新增一条精确的 CPE 当前 MAC 忽略规则。
3. `uci commit dhcp` 后重启 dnsmasq。
4. 检查生成的配置、`dnsmasq --test` 和 UDP/67 监听。

等价的通用操作如下，执行前把占位 MAC 换成你自己 CPE 实际确认的 MAC：

```sh
BACKUP="/root/dhcp.backup.$(date +%Y%m%d-%H%M%S)"
cp -p /etc/config/dhcp "$BACKUP"

uci add dhcp host
uci set dhcp.@host[-1].name='cpe-lan-mac-ignore'
uci set dhcp.@host[-1].mac='<CPE当前/出厂MAC>'
uci set dhcp.@host[-1].ip='ignore'
uci commit dhcp

/etc/init.d/dnsmasq restart
sleep 1
uci show dhcp | grep -E '^dhcp\.@host'
grep -E '^dhcp-(host|range|option)' /var/etc/dnsmasq.conf.cfg01411c
dnsmasq --test -C /var/etc/dnsmasq.conf.cfg01411c
netstat -lunp | grep ':67 '
```

验证重点：

- CPE 自身 MAC 对应 `ignore`；
- 下游客户端 MAC 没有出现在忽略规则里；
- `dhcp-range`、option 3、option 6 仍是预期值；
- dnsmasq 进程和 UDP/67 正常。

最后把 NanoPi 接到 CPE 的 LAN 侧，并让一台原来手工静态配置的设备改为自动获取。该设备自动获得 NanoPi 地址池中的 IPv4 地址，说明整条 DHCP 二层路径已通。

## 7. 为什么不先切 CPE 的“桥模式”

管理页显示该 CPE 支持“关闭桥模式 / 蜂窝桥模式 / 有线桥模式”，但页面提示表明这些模式是重改整机数据路径，而不是“只给 LAN 口做 DHCP”的开关：

- 蜂窝桥模式下同一时间只允许一个接入设备通过移动网络上网，WLAN 设备仅供管理。
- 有线桥模式下仅支持有线网络访问互联网，并要求上游路由器管理地址不能与本机管理地址冲突。
- 切换会断开网络并可能重启；防火墙、游戏加速、家长控制、虚拟服务器等功能会不可用。

在 CPE 本来就是“蜂窝 WAN + 普通 NAT + 自己关闭 DHCP”的情况下，没有必要先动桥模式。桥模式更适合单台下游路由器接管的场景，不适合让 CPE WiFi 下多台终端直接获取旁路由地址。

## 8. 只有一个网口时怎样分段调试

客观条件不允许“CPE、NanoPi、电脑”同时用网线连接时，不需要硬凑三台在线：

1. 电脑先直连 NanoPi，完成备份、修改、语法验证和服务检查。
2. 可在 NanoPi 上放置短期后台记录器，把 DHCP 事件、邻居、租约和到上游 `.1` 的连通状态写入持久文件；设置明确结束时间。
3. 把网线从电脑换到 CPE LAN 侧，让 NanoPi 单独与 CPE 组网；电脑不必在线。
4. 用手机等 WiFi 客户端改成自动地址，验证能否取得 NanoPi 地址池地址及正确网关。
5. 需要看日志时再把电脑换回 NanoPi。临时记录器是辅助，不改变 DHCP 行为。

这种分阶段方式也适合远程指导：先离线准备可回滚的单点配置，再做一次物理拓扑测试。

## 9. 可复用的排查顺序

出现“主路由/CPE 下设备拿不到旁路由发的 IP”时，按下面顺序查：

1. **列出事实**：谁做 WAN、谁做 NAT、谁开 DHCP、主路由当前 LAN IP 和模式。
2. **看服务**：NanoPi 的 `dhcp.lan`、生成配置、dnsmasq 进程、UDP/67、租约文件。
3. **看日志**：找 `DHCPDISCOVER/OFFER/REQUEST/ACK/NAK`，分别统计哪个 MAC 被忽略、谁只拿到 Offer、有没有 ACK。
4. **看二层位置**：NanoPi 是否确实在 CPE 的 LAN/WiFi 广播域内；下游客户端拿到的网关/DNS 是否 `.250`。
5. **核对 MAC 身份**：用 CPE 管理接口的当前/出厂 MAC、ARP、邻居表和实际 DHCP 日志交叉确认，不依据规则名猜测。
6. **只改一个变量**：先保护 CPE 自身精确 MAC，再确认 CPE DHCP 关闭、NanoPi 唯一 DHCP、客户端改为自动获取。
7. **分层验收**：先验证拿到地址和正确 option 3/6，再单独验证到 CPE `.1`、DNS、OpenClash 与外网。

最终要记住：DHCP 分配地址和三层上网是两件事；“CPE 自己是否拿到了旁路由地址”与“CPE 下面的客户端能否从旁路由拿到地址”也不是同一个问题。
