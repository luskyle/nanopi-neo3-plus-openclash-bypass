# 可复用经验总结

这份总结只保留能指导操作的结论。历史细节可以在其他文档里查，但判断是否生效以实际观测为准。

## 1. 工作模型

NanoPi 是唯一的 IPv4 DHCP 服务器，客户端把它当网关和 DNS；NanoPi 再把需要转发的流量交给主路由/CPE 做 NAT。

```text
主路由或 CPE 的 WAN
        │ NAT
        ▼
LAN/WiFi 二层网络 ───────── 下游客户端
        │
        └── NanoPi：DHCP、网关、DNS、OpenClash
                    │
                    └── 上游网关：主路由/CPE 的 LAN 地址
```

无论是普通无线路由器还是“蜂窝 WAN + 普通路由/NAT”的 CPE，关键条件都是：

1. 下游客户端和 NanoPi 在同一个二层广播域，DHCP 广播能直接到达 NanoPi。
2. 主路由/CPE 的 DHCP 关闭，NanoPi 是唯一 DHCP，避免两个服务器抢答。
3. NanoPi 的 DHCP option 3（网关）和 option 6（DNS）指向 NanoPi 自己。
4. NanoPi 有可用上游路由，能把转发流量交回正确的上游 LAN 地址。

CPE 不需要先领取一个 NanoPi 地址，再把地址“分发”给下游。每台客户端独立发 DHCP 请求，NanoPi 直接应答。

## 2. 这次实际发生了什么

已观察到的事实：

- NanoPi 的 dnsmasq 正常运行，UDP/67 在监听，配置里有有效地址池和 option 3/6，生成配置语法通过。
- 故障初期，某个 MAC 的 DISCOVER 被精确规则标记为 `ignored`；另一个 MAC 曾收到 OFFER。那时租约文件为空，不能把 OFFER 当成完整租约。
- CPE 管理接口当时报告：蜂窝 WAN 已连接、普通路由模式、桥模式关闭、NAT 开启、CPE DHCP 关闭。在线终端地址来源均报告为 `STATIC`，没有动态租约样本。
- CPE 的当前/出厂 MAC 与 LAN 地址 ARP 一致；原忽略规则保护的是另一个 CPE 网络身份。最终保留原规则，并增加了对当前/出厂 MAC 的精确忽略。
- 把 NanoPi 接到 CPE LAN 侧，并让下游设备改成自动获取后，用户确认设备自动拿到了 NanoPi 分配的地址。
- 最终复查：NanoPi 当前为 `192.168.8.250/24`，默认网关 `192.168.8.1` 可达；日志已记录多台客户端的 `DHCPDISCOVER → DHCPOFFER → DHCPREQUEST → DHCPACK`，`/tmp/dhcp.leases` 有 4 条不同客户端的动态租约；保留的两条精确 `ignore` 规则仍只命中 CPE 自身身份。

因此，**让客户端拿到地址的是正确的二层位置和唯一 DHCP 角色；增加 `ignore` 是防止 CPE 自身接受租约的保护措施，不是开启下游分配的开关。**

证据边界：证据是 NanoPi 的 dnsmasq 日志、租约表、路由/邻居和用户确认，不是逐客户端抓包，也没有替每台客户端逐一验证全部 TCP 转发和 OpenClash 规则；这些证据足以确认 DHCP 地址分配恢复正常。不要从“能拿到地址”直接推导出所有上网与代理路径都必然正常。

## 3. 怎样保护 CPE 不跳地址

只忽略已经从 CPE 管理接口、当前/出厂 MAC、ARP 或抓包交叉确认的**完整 MAC**。不要根据规则名称猜，也不要忽略整个厂商 OUI；同厂下游设备也会被误伤。

本次保留旧规则的原因不是证明它一定是某个硬件口，而是它只匹配一个精确的 CPE 侧网络身份，删除的收益不明确。新增规则如下：

```sh
# 在 NanoPi 上执行；先替换成你自己确认过的 MAC
sh scripts/openwrt-dhcp-guard.sh add '<CPE当前或出厂MAC>' 'cpe-lan-mac-ignore'
```

脚本会先备份 `/etc/config/dhcp`，仅新增一条 `ignore`，提交后重启 dnsmasq，并检查生成的 `dhcp-host=...` 规则。它不会修改地址池、option 3/6，也不会替你决定应该忽略哪个 MAC。

查看或撤销：

```sh
sh scripts/openwrt-dhcp-guard.sh list
sh scripts/openwrt-dhcp-guard.sh remove '<已确认不再需要忽略的MAC>'
```

## 4. 最短排查流程

先收集事实，不要先切桥接或删规则：

```sh
# NanoPi 上，只读
sh scripts/openwrt-dhcp-doctor.sh
```

脚本输出接口/路由、DHCP UCI、生成配置、UDP/67、租约、邻居和 DHCP 协议日志。判断顺序：

| 观察 | 结论 |
|---|---|
| `DHCPDISCOVER ... ignored` | 核对完整 MAC 和规则；不要把它当作下游客户端必然被拒 |
| 有 OFFER，没有 REQUEST/ACK | 服务器选到了地址并发出报价；客户端或链路尚未完成流程 |
| 有完整 ACK，租约文件有记录 | DHCP 地址分配链路已通 |
| 客户端有地址但上不了网 | 另查网关/option 3、到上游的转发、DNS、OpenClash；不要回头误判 DHCP |
| 日志完全没有下游客户端 Discover | 先查客户端是否还是静态地址，以及它和 NanoPi 是否同二层 |

## 5. 不建议做的事

- 不要为了“让下面能分地址”而让 CPE 接受一个它并不需要的租约。
- 不要同时长期开两个 DHCP；不要在 NanoPi 离线时仍让主路由/CPE DHCP 关闭。
- 不要把桥模式当作端口级 DHCP 过滤开关。不同厂商桥模式会重改整机数据路径并断网，先读页面警告。
- 不要仅凭“看起来应该如此”断言根因。区分：已观测事实、能解释事实的推断、还没验证的预期。

应急恢复和日常验收见 [README.md](README.md)；硬件参数见 [NanoPi NEO3 Plus](docs/hardware-and-flashing.md#1-硬件) 与 [5G CPE 5s](docs/cpe-h153-381.md)；脚本用法见各脚本头部注释。
