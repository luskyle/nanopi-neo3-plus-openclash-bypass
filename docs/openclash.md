# OpenClash 安装、策略与 DNS

## 1. 安装环境

设备报告：

```text
OpenWrt 25.12.5
rockchip/armv8
aarch64_generic
apk-tools 3.0.5
```

OpenWrt 25.12 使用 `apk`，不是旧 `opkg`。已装基础依赖包括 bash、curl、ca-bundle、dnsmasq-full、ip-full、kmod-tun、kmod-nft-tproxy 等。实际 OpenClash 包还缺 Ruby、ruby-yaml、libcap-bin，由 apk 安装。

## 2. 安装 OpenClash

使用 OpenClash 官方 release `v0.48.002`：

```text
luci-app-openclash-0.48.002.apk
SHA-256 f7ebbd43f9be15c5e6df26e5d0c03d50d0bb8f7fa4cc0d2c2bf048b08c0b155b
```

示例：

```sh
apk update
apk add --allow-untrusted /tmp/luci-app-openclash-0.48.002.apk
```

本次首次安装因为下载 ruby-yaml 被截断返回错误，随后显式补装：

```sh
apk add ruby-yaml libcap-bin
ruby -e 'require "yaml"; puts YAML.safe_load("a: 1")["a"]'
```

确认依赖：

```sh
apk info --depends luci-app-openclash
```

包声明的核心依赖包括 bash、ca-bundle、curl、dnsmasq-full、ip-full、kmod-tun、luci-compat、ruby、ruby-yaml、unzip。

## 3. Mihomo Meta 核心

OpenClash 首次尝试从 raw.githubusercontent.com 下载核心时，NanoPi 直连被重置。可从官方发布/官方仓库在另一台正常联网电脑下载后上传。

```
vernesong/OpenClash core/master/meta/clash-linux-arm64.tar.gz
SHA-256 aae510c46001b8784b1480be94c3c740db9b387e5419604abaafa4189cd99c6d
```

解压得到 `clash`，放入：

```sh
/etc/openclash/core/clash_meta
chmod 4755 /etc/openclash/core/clash_meta
/etc/openclash/core/clash_meta -v
```

后来为排除 AnyTLS 兼容问题，升级到 MetaCubeX/mihomo 正式版 `v1.19.35`：

```text
资产 mihomo-linux-arm64-v1.19.35.gz
SHA-256 c905e5b269be631c0b0335ea23e26693d168f01ffc6bedcd818f6e7fa86fcf94
version Mihomo Meta v1.19.35 linux arm64 with go1.26.12
```

升级核心后亚洲 AnyTLS 仍然短暂全灭，说明那次是上游节点问题，不是 alpha 独有。保留正式版以降低未知风险。

## 4. 订阅配置

本项目从用户自己的 Clash Verge profile 复制到 NanoPi，仅存在设备：

```text
/etc/openclash/config/<profile>.yaml  权限 600
```

仓库不分发 profile。请使用自己的合法订阅。

OpenClash 选择配置：

```sh
uci set openclash.config.config_path='/etc/openclash/config/<profile>.yaml'
```

OpenClash 会生成运行配置到 `/etc/openclash/<profile>.yaml`。不要手工改生成文件，改源 profile 或 UCI 后重启。

## 5. UCI 关键项

最终使用：

```sh
uci set openclash.config.enable='1'
uci set openclash.config.core_type='Meta'
uci set openclash.config.core_version='linux-arm64'
uci set openclash.config.en_mode='fake-ip'
uci set openclash.config.operation_mode='fake-ip'
uci set openclash.config.proxy_mode='rule'
uci set openclash.config.enable_redirect_dns='1'
uci set openclash.config.router_self_proxy='1'
uci set openclash.config.enable_udp_proxy='1'
uci set openclash.config.disable_udp_quic='0'
uci set openclash.config.intranet_allowed='1'
uci set openclash.config.enable_rule_proxy='0'
uci set openclash.config.ipv6_enable='0'
uci set openclash.config.ipv6_dns='0'
uci set openclash.config.stream_auto_select='0'
uci set openclash.config.smart_enable='0'
uci commit openclash
/etc/init.d/openclash enable
/etc/init.d/openclash restart
```

`disable_udp_quic`：

- `1`：丢弃 UDP/443，强制应用回退 TCP，有时更稳，但部分应用可能卡在等待。
- `0`：允许 QUIC/UDP 走代理，需要节点支持 UDP（AnyTLS `udp: true` 或支持 UDP 的 SS）。

实际做过两种模式测试；最终改为 `0` 以排除 Play 商店 QUIC 卡住。若你的节点 UDP 不稳定，可以改回 `1`。

## 6. 所有代理流量使用最低延迟节点

目标不是固定美西或亚洲，而是：**凡是规则判定需要代理的流量，统一进入 URLTest 自动选择当前可用最低延迟节点**。

策略关系：

```text
⚡️ 代理       -> 🔄 自动
📺 流媒体     -> ⚡️ 代理 -> 🔄 自动
🤖 AI 服务    -> ⚡️ 代理 -> 🔄 自动
其他（默认） -> ⚡️ 代理 -> 🔄 自动
🍎 苹果服务   -> ✅ 直连
国内规则      -> DIRECT
```

源 profile 的 URLTest 组修改为：

```yaml
- name: "\U0001F504 自动"
  type: url-test
  url: https://www.gstatic.com/generate_204
  interval: 30
  tolerance: 0
  lazy: false
  proxies:
    # 只保留真实节点
```

解释：

- `interval: 30`：每 30 秒持续测速。
- `tolerance: 0`：严格选最低延迟，不为了减少切换而接受更大延迟。
- `lazy: false`：组不被使用时也检测，避免恢复流量时才发现节点已坏。
- `tolerance` 不是“节点稳定性”保证；节点可能在两次检测间突然失效，表现仍可能短暂卡顿。

### 6.1 清理伪节点

某些订阅在 proxies/自动组中混入：

```text
当前网址：...
剩余流量：...
套餐到期：...
流量重置：...
```

它们用于显示订阅状态，不是真正可转发流量的节点。URLTest 在某些时刻可能误选它们。本项目从 `🔄 自动` 组成员中删除这 4 类条目，只保留真实节点。

### 6.2 关闭流媒体自动改写

实际日志出现：

```text
【Disney Plus】Group:【📺 流媒体 ➟ ✅ 直连 ➟ DIRECT】unlock test failed!
【HBO Max】... not support unlock! start auto select unlock proxy...
```

OpenClash 的 `stream_auto_select` 被设为 `1` 后，看门狗每 10 秒运行解锁测试，并擅自修改 `📺 流媒体`，把 YouTube 视频域改成了直连。Fake-IP 下直连 `googlevideo.com` 又需要真实 DNS，随后大量超时。

关闭：

```sh
uci set openclash.config.stream_auto_select='0'
uci set openclash.config.smart_enable='0'
uci commit openclash
/etc/init.d/openclash restart
```

并通过控制面板把 `⚡️ 代理` 选回 `🔄 自动`、`📺 流媒体` 与 `🤖 AI 服务` 选回 `⚡️ 代理`。验证超过 10～30 秒后没有被再次改写。

## 7. DNS

### 7.1 实际故障

OpenClash 初次自动补全的配置类似：

```yaml
nameserver:
  - 114.114.114.114
  - 119.29.29.29
  - 8.8.8.8
  - 1.1.1.1
fallback:
  - https://dns.cloudflare.com/dns-query
  - https://dns.google/dns-query
```

实际网络里直连 `dns.google`/`dns.cloudflare.com` 的 DoH 经常超时/重置，`8.8.8.8`、`1.1.1.1` 直连也不可靠。日志大量出现：

```text
dns resolve failed: all DNS requests failed, first request: https://dns.google...
```

影响直连目标、NTP、未命中规则域名，甚至应用状态检查。

### 7.2 修正后的源 profile DNS

```yaml
dns:
  enable: false
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - 114.114.114.114
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
```

源文件 `enable: false` 是原订阅占位；OpenClash 运行时会生成：

```yaml
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  listen: 0.0.0.0:7874
  nameserver: [223.5.5.5, 119.29.29.29, 114.114.114.114]
  proxy-server-nameserver: [223.5.5.5, 119.29.29.29]
```

这样：

- 普通域名/代理节点域名有可达解析；
- 不再有直连失败的 DoH；
- 代理请求匹配后由节点端解析或按域名转发；
- Fake-IP 映射只在本地 198.18/16 中使用。

Fake-IP 下 `dig` 返回 `198.18.x.x` 是正常现象，不代表公网解析错误。不要把 `198.18.*` 写进静态路由。

## 8. Google/Play 规则修正

原 profile 有一条排在前面的：

```yaml
- DOMAIN-SUFFIX,safebrowsing.googleapis.com,DIRECT
```

这会绕过后面通用的 Google 代理规则。Play Protect/安装校验可能需要该域。实际删除了这条直连规则，让它落到 `DomainKeyword google -> ⚡️ 代理`。

同时把 `其他（默认）` 从 `✅ 直连` 切到 `⚡️ 代理`。否则未命中规则的海外域名在 Fake-IP 直连模式下解析失败，手机后台看到大量超时。保留 1053 条 DIRECT 规则和苹果直连组。

## 9. 验证

### 9.1 API

控制面板 API 需要 UCI `dashboard_password`：

```sh
S=$(uci get openclash.config.dashboard_password)
curl -sS -H "Authorization: Bearer $S" http://127.0.0.1:9090/version
curl -sS -H "Authorization: Bearer $S" http://127.0.0.1:9090/proxies
curl -sS -H "Authorization: Bearer $S" http://127.0.0.1:9090/connections
curl -sS -H "Authorization: Bearer $S" http://127.0.0.1:9090/rules
```

### 9.2 日志

```sh
tail -n 100 /tmp/openclash.log
logread | tail -n 100
```

期望：

```text
[TCP] client --> www.baidu.com:443 ... using DIRECT
[TCP] client --> www.google.com:443 ... using ⚡️ 代理[节点]
[TCP] client --> www.youtube.com:443 ... using 📺 流媒体[节点]
```

### 9.3 实际请求

```bash
curl --noproxy '*' -4 -sS -o /dev/null -w '%{http_code} %{time_total}\n' https://www.baidu.com/
curl --noproxy '*' -4 -sS -o /dev/null -w '%{http_code} %{time_total}\n' https://www.google.com/generate_204
curl --noproxy '*' -4 -sS -o /dev/null -w '%{http_code} %{time_total}\n' https://www.youtube.com/
curl --noproxy '*' -4 -sS -o /dev/null -w '%{http_code} %{time_total}\n' https://redirector.googlevideo.com/generate_204
```

实际观测到部分上游节点延迟约 250～1500ms，且少量节点会间歇性失败。URLTest 可自动切换，但不能修复服务商线路本身。

## 10. 订阅更新

本项目复制的是静态 profile，没有配置自动更新。订阅节点变化后，应：

1. 在安全环境更新 profile；
2. 重新应用 URLTest、伪节点清理、DNS 和规则修正；
3. `chmod 600 /etc/openclash/config/*.yaml`；
4. `/etc/init.d/openclash restart` 并验收。

不要把含订阅密钥的配置提交到 Git。

