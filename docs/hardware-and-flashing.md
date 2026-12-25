# 硬件、固件与刷写记录

## 1. 硬件

设备：**FriendlyElec NanoPi NEO3 Plus**，本项目使用的是 1GB 内存版本。

下表中“官方规格”来自 FriendlyELEC Wiki（2026-12-25 核对），“本机实测”来自当前设备；两者不混写。

| 项目 | 官方规格或本机实测 |
|---|---|
| SoC | Rockchip **RK3528A**；本机 device tree 同时报告 `rockchip,rk3528a` 和 `friendlyelec,nanopi-neo3-plus` |
| CPU | 四核 ARM Cortex-A53；本机 `/proc/cpuinfo` 报告 4 个 processor |
| GPU / VPU | ARM Mali-450 GPU；官方规格列出 4K H.264/H.265 60fps 解码 |
| 内存 | 官方页面标注 LPDDR4，未在该页列出容量档位；本机 `MemTotal=987636 kB`，对应 1GB 标称级别 |
| 有线网络 | 1 个原生 Gigabit Ethernet；本机只有 `eth0` 物理网卡，协商 `1000Mb/s`、全双工 |
| 无线 | 无板载 WiFi；本机 `/sys/class/net` 和无线设备目录均无 WLAN 接口 |
| 启动/系统存储 | 支持 microSD，亦可安装可选 eMMC 模块；本项目当前系统根为 overlay，`df` 报告约 1.5GB 可用根空间 |
| USB | 1 个 USB 3.0 Host Type-A；1 个 USB 2.0 Host Type-C，与 Type-C 供电输入共用端口 |
| 扩展 | 26-pin FPC GPIO、3.3V Debug UART（1500000bps）、2-pin 低功耗 RTC 电池座、4-pin 扬声器座、2-pin 5V 风扇座 |
| 按键与指示灯 | GPIO、MASK（eMMC 升级）按键；SYS、LED1 两个 GPIO 控制 LED |
| 供电 | 板级规格 DC 5V/2A，通过 USB-C 或 2.54mm 排针；官方入门指南建议 5V/3A 以上适配器，外设功耗另计 |
| 尺寸 | PCB 48 × 48 × 1.2mm |

官方资料：[NanoPi NEO3 Plus Wiki](https://wiki.friendlyelec.com/wiki/index.php/NanoPi_NEO3_Plus)。官方 Wiki 是硬件规格来源；具体内存容量、系统版本和链路速率以本机查询为准。`/proc/cpuinfo` 的芯片序列号属于设备个体信息，不写进仓库。

OpenClash 在单网口无无线设备上运行时，建议 LAN 直接使用 `eth0`，不要保留一个只包含 `eth0` 的 `br-lan` 桥。早期保留网桥没有立即报错，但 OpenClash 配置页明确提示无 WLAN 设备应关闭 LAN bridge。

## 2. 官方 OpenWrt 支持结论

在本次核对时：

- openwrt.org Firmware Selector 和 downloads 的 `rockchip/armv8` 稳定版、快照中没有 NanoPi NEO3 Plus profile；
- 另外抽查过 `25.12.7`、`24.10.8`、`23.05.6`、`22.03.7`、`21.02.7` 等目录，没有发现 Neo3 对应镜像；
- 不要把 NanoPi R2S、R4S、Zero2 等相似但不同 DTB/网卡拓扑的镜像刷进来。

最终使用 FriendlyElec 官方 FriendlyWrt：

- 发布仓库：`friendlyarm/Actions-FriendlyWrt`
- 资产：`R28S-Zero2-NEO3Plus-Series-FriendlyWrt-25.12.img.gz`
- 观察到的发布标签：`FriendlyWrt-2026-10-13`
- 设备内报告：

```text
DISTRIB_ID='OpenWrt'
DISTRIB_RELEASE='25.12.5'
DISTRIB_TARGET='rockchip/armv8'
DISTRIB_ARCH='aarch64_generic'
kernel 6.1.141
board_name friendlyelec,nanopi-neo3-plus
```

FriendlyWrt 是厂商基于 OpenWrt 的构建，包含厂商脚本、驱动和附加软件，不等同于 openwrt.org 原版。本文陈述的是当时核对结果，未来官方支持情况可能变化，请以最新官方页面为准。

## 3. SD 卡与读卡器

### 3.1 “叮咚”不等于识别到卡

USB 读卡器插入时主机响一声只说明 USB 读卡器控制芯片枚举成功。实际遇到：

- `lsusb`：`Super Top microSD card reader (SY-T18)`
- 驱动：`usb-storage`、`sd` 正常绑定
- `/dev/sda` 存在，但 `size=0`
- 内核日志：`[sda] Media removed, stopped polling`

这不是缺驱动，而是读卡器没有检测到介质。换 16GB SDHC 卡后立即识别为约 14.7GiB。

128GB SD 卡通常是 SDXC。老式 microSD 读卡器可能只支持 SD/SDHC，最大 32GB；即使卡完全正常，也可能表现为容量 0、无卷。应使用明确支持 SDXC/UHS-I 的读卡器，并用小容量卡交叉验证。

### 3.2 识别成功示例

```text
sda 15.7 GB USB Mass Storage Device
sda1 14.7 GB vfat /media/user/disk
kernel: [sda] 30727168 512-byte logical blocks
```

写整卡前必须卸载 `sda1` 及所有分区。目标应是整盘 `/dev/sda`，不是 `/dev/sda1`，更不能写成 NVMe 系统盘。

## 4. 镜像校验

下载后先对压缩包做 SHA-256：

```bash
sha256sum R28S-Zero2-NEO3Plus-Series-FriendlyWrt-25.12.img.gz
```

本次实际资产：

```text
0724d870ff5750d99093d535f8386ea24b22bc5567e9ef7c17ad034bbb829cac
```

解压后大小：

```text
3,584,000,000 bytes
```

用 `gzip -t` 测试压缩流完整。解压后的普通镜像 SHA-256：

```text
282f22f19474af62015d674d26c79d18fa4afe7caffb59a7640c81ea3c540238
```

## 5. Linux 下安全写入思路

本项目实际通过 UDisks2 `OpenDevice("rw")` 获取可写块设备 FD，再 gzip 解压流式写入并 `fsync`。这种方式适用于普通桌面用户通过系统认证后写可移动设备，但脚本需要 UDisks DBus 和 Polkit，不建议直接复制到不熟悉的环境。

通用手工流程如下，**务必逐项确认设备名**：

```bash
# 1. 查卡，不要猜设备名
lsblk -b -o NAME,SIZE,TYPE,TRAN,VENDOR,MODEL,SERIAL,RO,RM,MOUNTPOINTS

# 2. 卸载卡的所有分区
udisksctl unmount -b /dev/sda1

# 3. 验证镜像
sha256sum friendlywrt.img.gz
gzip -t friendlywrt.img.gz

# 4. 解压流式写整盘（示例设备 /dev/sda，先确认容量与型号）
gzip -dc friendlywrt.img.gz | sudo dd of=/dev/sda bs=4M iflag=fullblock oflag=direct conv=fsync status=progress

# 5. 让内核重读分区
sudo blockdev --rereadpt /dev/sda
lsblk -f /dev/sda
```

写后验证可以再从卡回读相同长度并计算解压镜像 SHA-256：

```bash
sudo head -c 3584000000 /dev/sda | sha256sum
```

本次完整回读结果与解压源一致：

```text
282f22f19474af62015d674d26c79d18fa4afe7caffb59a7640c81ea3c540238
```

## 6. 分区布局

写入后的卡被内核识别为 10 个 GPT 分区：

| 分区 | 大小 | 用途 |
|---|---:|---|
| sda1 | 4MB | uboot |
| sda2 | 4MB | misc |
| sda3 | 4MB | dtbo |
| sda4 | 16MB | resource |
| sda5 | 40MB | kernel |
| sda6 | 32MB | boot |
| sda7 | 32MB | recovery |
| sda8 | 约 1.34GB | ext4 rootfs |
| sda9 | 约 1.61GB | ext4 userdata |
| sda10 | 剩余卡空间 | ext4 opt，可自动扩容 |

首次启动会自动扩展并初始化，需要等待约 30～60 秒，部分慢卡更久。

## 7. 首次接管：默认网口陷阱

该 FriendlyWrt 镜像的板级初始化把 `eth0` 设为 WAN DHCP 客户端，把 `wlan0` 当作 LAN；NEO3 Plus 没有板载 `wlan0`。因此：

- 直连电脑时它不会提供 `192.168.2.1`；
- 插到主路由 LAN 后，它会作为 DHCP 客户端获得一个主路由网段地址；
- 再用 SSH 登录这个临时地址，把 `eth0` 改为静态 LAN。

这也是为什么“听得到 USB/网口声音、链路 1Gbps、却没有管理页”仍可能只是默认角色不符合预期。

