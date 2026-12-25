# 用 ADB 定位 Android Play 商店“等待中”

本记录来自一台 OPPO/OnePlus `PHB110`、Android 16 设备。最终并未仅靠旁路由彻底解决 Play 商店问题，但 ADB 明确区分了“网络没有下载流量”和“Play 地区限制/下载器超时”。

## 1. 开启无线调试并连接

手机：设置 → 开发者选项 → WLAN 无线调试。

电脑原无 `adb`，从 Google 官方下载 Platform Tools 到临时工作目录。Android 11+ 无线调试首次连接需配对：

1. 手机打开“使用配对码配对设备”，显示 6 位码和 `IP:port_pair`。
2. 电脑：

```bash
adb pair 手机IP:pair_port 六位配对码
```

3. 配对成功后查 mDNS 连接端口：

```bash
adb mdns services
# 示例：adb-xxxx _adb-tls-connect._tcp 192.168.8.150:43495
adb connect 192.168.8.150:43495
adb devices -l
```

注意：配对端口和连接端口不同；配对码是一次性的，不要写进公开仓库。

## 2. 基础检查

```bash
adb -s IP:PORT shell 'getprop ro.product.model; getprop ro.build.version.release; date; uptime; df -h /data'
adb -s IP:PORT shell 'dumpsys wifi | grep -E "SSID:|IP address|Link speed|Frequency|RSSI" | tail'
adb -s IP:PORT shell 'dumpsys connectivity | grep -E "NetworkAgentInfo|VALIDATED|DnsAddresses"'
```

实际看到：

- 5GHz、5180MHz、WiFi 6/7 高链路速率、RSSI 约 -40 dBm；
- 网络 `VALIDATED`、`NOT_METERED`；
- 存储剩余约 105GB；
- 自动时间正确；
- 数据节省、低电耗关闭；
- Play 服务更新到 2026-12；
- Play 商店版本较旧：`40.1.20-23 [0] [PR] 614033715`，lastUpdateTime 2024-11-11。

因此存储不足、时间错误、WiFi 信号弱、IPv6 不是当时主要解释。

## 3. 检查 Play 商店实际下载状态

清空 logcat，强制停止并重新打开：

```bash
adb -s IP:PORT logcat -c
adb -s IP:PORT shell am force-stop com.android.vending
adb -s IP:PORT shell monkey -p com.android.vending -c android.intent.category.LAUNCHER 1
adb -s IP:PORT logcat -d -v threadtime > play.log
```

或直接打开详情页：

```bash
adb -s IP:PORT shell am start -a android.intent.action.VIEW -d 'market://details?id=com.facebook.aura'
```

过滤：

```bash
grep -E 'Finsky|Cronet|Download|onRedirect|onError|failed\[|INSTALL_ERROR' play.log
```

关键日志：

```text
RetryDownloadJob: Running RetryDownloadJob
Queuing download (request id: 6779)
onGetDownload(... title=Muse from Meta, status=running, bytes_downloaded=0, total_bytes=35354195,
  retry[count=3, ...])
CronetDownloader: onRedirectReceived
... 30 seconds later ...
receive resource status onError ... status=failed[8]
status=INSTALL_ERROR, status_code=6566
```

这说明：

- Play 商店确实创建了 APK 和额外资源两个下载；
- 状态从 QUEUED → RUNNING；
- 收到重定向后 30 秒内没有下载任何字节；
- 最终下载器超时并报安装错误。

## 4. 对照旁路由连接

OpenClash API：

```sh
S=$(uci get openclash.config.dashboard_password)
curl -sS -H "Authorization: Bearer $S" http://127.0.0.1:9090/connections
```

手机正常连接包括：

- `play.google.com`
- `play.googleapis.com`
- `play-fe.googleapis.com`
- `play-lh.googleusercontent.com`
- `android.clients.google.com`
- `beacons.gvt2.com`
- `mtalk.google.com`

但始终没有看到 APK 下载目标：

- `dl.google.com`
- `edgedl.me.gvt1.com`
- `*.gvt1.com` 下载大流量
- `commondatastorage.googleapis.com`

同一时间电脑经同一旁路由访问这些域均可达（302/400），说明不是 NanoPi 到 CDN 的普通 IPv4 路由问题。

## 5. QUIC/UDP

早期 OpenClash `disable_udp_quic=1` 会 reject `udp/443`，nft 计数器持续增加。改为：

```sh
uci set openclash.config.enable_udp_proxy='1'
uci set openclash.config.disable_udp_quic='0'
uci commit openclash
/etc/init.d/openclash restart
```

之后手机确实出现 UDP/443 到 Play 域的连接，但 APK 仍未开始下载。说明启用 QUIC 对某些 Google 功能有帮助，但不是该次等待中的唯一原因。

若节点 UDP 质量差，可改回 `disable_udp_quic=1` 强制 TCP。

## 6. UI 发现地区限制

用 UIAutomator：

```bash
adb -s IP:PORT shell uiautomator dump /data/local/tmp/ui.xml
adb -s IP:PORT exec-out cat /data/local/tmp/ui.xml > ui.xml
```

`Muse from Meta` 页面显示：

```text
该应用在当前国家/地区暂时不提供
```

页面其他推荐应用仍显示“安装”。把代理临时切到美西后页面仍提示不提供，说明不是简单的当前出口 IP，而可能与 Google 账号/商店国家、应用地区许可、缓存状态有关。

结论：

- “Muse from Meta 不可用”有明确地区限制证据；
- 历史待安装任务虽拿到过 35MB 的下载描述和重定向，但 Cronet 在重定向后 0 字节超时；
- 不能把 Play 等待中全部归因于旁路由。

## 7. 手机侧排查顺序

在 ADB 确认无下载字节后，可依次做：

1. 取消等待任务；
2. Google Play 商店 → 强制停止 → 清除缓存/全部数据（会重新登录）；
3. Google Play 服务 → 清除缓存（通常不要清全部数据）；
4. 系统“下载管理器” → 清除缓存和数据；
5. 检查 Google 账号国家/地区、付款资料、应用是否在商店国家上架；
6. 用商店明确可安装的免费小应用对照；
7. 必要时更新 Google Play 商店/服务，或换到受支持账号/地区；
8. 检查 5GHz，不要用拥堵 2.4GHz 下载大包；
9. 若仍失败，抓 `logcat` 中 `CronetDownloader/onError` 与 OpenClash `/connections` 后再判断。

## 8. 隐私

- ADB 配对码用完即失效；
- 设备序列号、无线调试端口、账号 ID 不应公开；
- 本文所有 IP/设备数据均为本地实验示例，公开仓库不含实际配对码或账号令牌。

