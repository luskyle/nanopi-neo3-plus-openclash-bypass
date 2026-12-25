# 故障恢复手册（重点）

本手册按“先恢复全家上网，再修旁路由，最后恢复自动分流”的顺序编写。发生故障时不要同时改多个设备，也不要急着重刷 SD 卡。

## 0. 先判断故障层级

| 现象 | 最可能层级 | 先去哪里 |
|---|---|---|
| 主路由 WiFi 搜不到、主路由所有灯异常 | 主路由电源/硬件 | 第 1 节 |
| WiFi 能连但所有设备长期得不到 IP | 主路由 DHCP 关闭 + NanoPi 离线/换网段 | 第 2、3 节 |
| 主路由 WiFi 仍在广播，但文档里的网关打不开 | 实际管理地址与假设不一致或局域网配置变化 | 第 2 节 |
| NanoPi SSH/LuCI 正常，只有外网规则异常 | OpenClash/订阅/DNS | 第 5 节 |
| 关闭本机 Clash 后电脑断网，但手机正常 | 本机残留代理环境 | 第 6 节 |
| NanoPi 无法启动、SD 卡损坏 | 固件/存储/供电 | 第 7 节 |

## 1. 主路由完全无反应

1. 检查电源适配器、插座和主路由电源灯。
2. 断电 30 秒再上电，等待 2～3 分钟。
3. 确认 2.4GHz/5GHz WiFi 是否重新出现，LAN 口灯是否亮。
4. 若所有灯不亮，换同规格电源适配器；仍不亮则主路由硬件故障。
5. 若主路由能启动但设备无 IP，继续第 2、3 节。

## 2. 主路由还活着，但找不到管理地址

### 2.1 不要只试旧地址

历史记录中曾观察到主路由从 `192.168.8.1` 切换到 `192.168.9.1`，WiFi 名称和 MAC 没变，旧网段设备失效；之后设备重置/重配，当前实测又回到 `192.168.8.1`。这说明管理地址可能变化，不能把文档示例当成当前探测结果。

当时为什么切换没有日志证据。网段冲突保护只是可能解释；可靠做法是先用 ARP/邻居表和实际 HTTP 响应找到当前地址，再恢复管理。

### 2.2 用电脑有线口直连主路由 LAN

保持电脑 WiFi 连手机热点用于查资料。把电脑网线插到主路由 LAN 口，然后：

```bash
cd nanopi-neo3-plus-openclash-bypass
bash scripts/emergency-router-access.sh eno1 192.168.8.1
```

脚本做的事：

- 给 `eno1` 配置 `192.168.8.222/24`；
- 设置 `ipv4.never-default yes`，不抢 WiFi 默认路由；
- 禁用该临时连接的 IPv6；
- 用 `curl --interface eno1 --noproxy '*'` 验证主路由 HTTP 是否可达。

可自定义：

```bash
ROUTER_IP=192.168.8.1 HOST_IP=192.168.8.222 bash scripts/emergency-router-access.sh eno1
```

如果现场实际地址是曾出现过的 `192.168.9.1`，就把参数换成它；不要修改脚本去硬套文档示例。

### 2.3 仍不知道真实网关时

在电脑上查看邻居表：

```bash
ip neigh show dev eno1
```

主路由可能通过 gratuitous ARP 出现在新网段。例如曾看到：

```text
192.168.8.1 lladdr 42:59:5e:c4:ac:c0 REACHABLE
```

也可以查看主路由机身标签、手机扫描 WiFi 网关，或在主路由恢复默认后按标签地址访问。不要盲目扫描公网或对不属于自己的网络进行探测。

## 3. 全屋断网：先重新打开主路由 DHCP

这是本项目架构中最重要的应急动作。

1. 按第 2 节让电脑能打开主路由管理页，例如 `http://192.168.8.1`。
2. 登录主路由。
3. 找到 LAN/DHCP 设置。
4. 打开 **DHCP 服务器** 开关并保存。
5. 保持 LAN 地址为主路由实际地址，例如 `192.168.8.1`，掩码 `255.255.255.0`。
6. 手机、电脑断开 WiFi 再重连，应获得 `192.168.8.x`。

此时恢复的是普通直连上网：

- 网关：`192.168.8.1`
- DNS：`192.168.8.1`
- OpenClash 暂不接管客户端流量

**在 NanoPi 修复并验证之前，不要再次关闭主路由 DHCP。** 不要长期同时运行两个 DHCP，否则客户端可能随机拿到网关 `.1` 或 `.250`，表现为时好时坏、无法访问部分页面。

## 4. NanoPi 离线或需要重置网络

### 4.1 直连电脑检查 NanoPi

电脑保持 WiFi 连主路由或手机热点，把 NanoPi 用网线直连电脑另一个有线口（如 `eno1`）。

正常时：

- NanoPi 的 DHCP 会给电脑分配地址，例如 `192.168.8.223`；
- SSH/HTTP 通常在 30～60 秒后可用；
- 直接用电脑访问 `http://192.168.8.250/` 或 `ssh root@192.168.8.250`。

如果电脑同时有 WiFi 默认路由和 NanoPi 有线 DHCP 默认路由，应让直连有线连接不抢默认路由：

```bash
# 找到 eno1 当前连接 UUID
nmcli -t -f UUID,NAME,DEVICE connection show --active
nmcli connection modify <UUID> ipv4.never-default yes
nmcli connection up <UUID>
```

这样仍然可以访问 NanoPi 所在网段，但互联网继续走 WiFi。排查完成后如需要恢复正常 DHCP 行为，可撤销：

```bash
nmcli connection modify <UUID> ipv4.never-default no
```

### 4.2 NanoPi 还运行，但想改回能上网的网段

OpenWrt 上已有备份：

- `/root/openwrt-config-before-bypass.tar.gz`
- `/root/openwrt-config-before-openclash.tar.gz`
- `/root/openwrt-config-before-subnet9.tar.gz`

查看备份：

```sh
ls -lh /root/openwrt-config-*.tar.gz
tar -tzf /root/openwrt-config-before-subnet9.tar.gz | head
```

恢复前先把当前配置另存：

```sh
tar -czf /root/openwrt-config-before-restore-$(date +%Y%m%d-%H%M%S).tar.gz /etc/config
```

恢复示例：

```sh
tar -xzf /root/openwrt-config-before-subnet9.tar.gz -C /
sync
reboot
```

恢复后核对：

```sh
uci show network
uci show dhcp.lan
ip -4 addr
ip route
```

### 4.3 用脚本把 NanoPi 迁移到实际主路由网段

主路由是 `192.168.8.1`、NanoPi 要改为 `192.168.8.250` 时：

```sh
sh migrate-nanopi-subnet.sh 192.168.8.250 192.168.8.1 reboot
```

脚本会：

1. 备份 `/etc/config`；
2. 设置 `network.lan.ipaddr/netmask/gateway/dns`；
3. 重建 `dhcp_option`：option 3 网关和 option 6 DNS 都指向 NanoPi 自己；
4. 将 DHCPv4 设为 server、移除 `ignore`；
5. 运行 `fw4 check`；
6. 可选重启。

验证：

```sh
ip -4 addr show eth0
ip route
uci show dhcp.lan
grep -E '^dhcp-range|^dhcp-option' /tmp/etc/dnsmasq.conf.*
netstat -lnup | grep ':67 '
```

应看到：

```text
eth0 inet 192.168.8.250/24
default via 192.168.8.1
dhcp-range ... 192.168.8.100,192.168.8.249 ...
dhcp-option ... 3,192.168.8.250
dhcp-option ... 6,192.168.8.250
udp ... :67 ... dnsmasq
```

## 5. OpenClash 故障但 SSH 仍可用

### 5.1 先停止代理、恢复普通 DNS

```sh
/etc/init.d/openclash stop
```

检查：

```sh
ip route
nslookup www.baidu.com 127.0.0.1
logread | tail -n 50
```

如果 DNS 仍指向已停止的 `127.0.0.1#7874`：

```sh
uci show dhcp.@dnsmasq[0]
```

OpenClash 正常停止时通常会恢复 dnsmasq。也可以重启设备让关闭状态生效：

```sh
uci set openclash.config.enable='0'
uci commit openclash
reboot
```

此时 NanoPi 的 DHCP 应继续工作，客户端可以直连主路由上网。

### 5.2 策略组被自动改坏

检查：

```sh
uci get openclash.config.stream_auto_select
```

必须为 `0`。若为 `1`：

```sh
uci set openclash.config.stream_auto_select='0'
uci set openclash.config.smart_enable='0'
uci commit openclash
/etc/init.d/openclash restart
```

若订阅中 `📺 流媒体` 被改成了 `✅ 直连`，在 OpenClash 控制面板手动改回 `⚡️ 代理`，确认 `⚡️ 代理` 选择 `🔄 自动`。

### 5.3 OpenClash 核心缺失/损坏

官方 APK 与核心校验值见 README。OpenClash 自带核心更新可能访问 GitHub 失败；可在正常网络电脑下载官方包，经 `scp` 上传后用 `gzip -dc` 写入 `/etc/openclash/core/clash_meta`，`chmod 4755`，再重启服务。具体见 [openclash.md](openclash.md)。

## 6. 本机关闭 Clash 后断网

### 6.1 现象

- 关闭 Clash 后浏览器报“代理服务器拒绝连接”；
- Codex 显示“正在重新连接”；
- `ping` 域名失败。

### 6.2 根因

Clash Verge 曾设置 `http_proxy/https_proxy=http://127.0.0.1:7897`。已运行的 GNOME Shell、Codex、WPS 等进程仍继承旧变量。只清除 systemd 环境不会更新已运行进程。

### 6.3 恢复

```bash
# 临时检查直连网络是否正常，绕过本机应用代理
curl --noproxy '*' -4 -I https://www.baidu.com/
curl --noproxy '*' -4 -I https://www.google.com/generate_204
```

如果这些成功，说明网络正常，只是本机代理环境坏：

```bash
systemctl --user unset-environment \
  http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY no_proxy NO_PROXY
```

退出 Clash Verge，确认 7897 不再监听：

```bash
ss -lntp | grep ':7897' || echo stopped
```

重启电脑/注销重新登录。Firefox 可在 profile 下加入 `user.js`：

```js
user_pref("network.proxy.type", 0);
```

注意：OpenClash Fake-IP 会把域名解析成 `198.18.x.x`，并拒绝 Fake-IP 的 ICMP，因此 `ping 域名` 失败不代表浏览器不能上网。使用 HTTPS 测试或 `ping 223.5.5.5` 这类公网 IP。

## 7. 最坏情况：重新刷写 SD 卡

仅在确认 NanoPi 无法启动、配置完全丢失或 SD 卡损坏时执行。

1. 使用支持 SDXC 的读卡器（若卡是 128GB）。
2. 下载 FriendlyElec 官方 FriendlyWrt 新文件并核对 SHA-256。
3. 确认目标块设备是 SD 卡，不是系统 NVMe。
4. 卸载目标卡所有分区。
5. 解压镜像流式写入整卡，`fsync` 后完整回读比对。
6. 插卡启动，等待 30～60 秒。
7. 重新执行 [network.md](network.md) 和 [openclash.md](openclash.md) 的配置。

详细安全步骤见 [hardware-and-flashing.md](hardware-and-flashing.md)。

## 8. 恢复后的收尾

1. 主路由 DHCP 暂时保持开启，先确认所有设备普通上网恢复。
2. 确认 NanoPi `http://192.168.8.250/` 可打开，OpenClash 运行。
3. 保存一份最新配置备份。
4. 在主路由关闭 DHCP，让 NanoPi 成为唯一 DHCP。
5. 让一台电脑/手机重新获取租约，确认网关和 DNS 都是 `192.168.8.250`。
6. 运行 `bash scripts/verify-bypass.sh 192.168.8.250`。
7. 验证百度直连、Google/YouTube 代理正常。
8. 如果又失败，立即按第 3 节重新打开主路由 DHCP，不要等到所有设备租约过期。

