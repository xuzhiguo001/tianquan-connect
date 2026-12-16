# Project Specification: 天泉连接 (TianQuan Connect) — 跨平台双节点智能分流 VPN 客户端 (Windows & Android)

## 1. 项目品牌与定位目标

开发一款名为 **「天泉连接」（英文标识：`TianQuan Connect`，包名标识：`com.tianquan.connect`）** 的专属极简跨平台 VPN 客户端（支持 Windows 10/11 桌面端与 Android 手机端），专供个人与天泉团队在【中国大陆】与【尼日利亚】两地无缝访问全球网络，并配套提供 Ubuntu 服务器端一键节点部署脚本。

* **品牌与命名规范**：
  * **软件中文显示名**：`天泉连接`（桌面窗口标题栏、系统托盘悬停提示、Android 桌面应用图标名称统一显示为「天泉连接」）。
  * **工程与二进制包标识**：`tianquan_connect` / `TianQuan-Connect`。
* **核心架构原则**：严禁从零手写底层加密隧道协议与虚拟网卡驱动，客户端底层必须内嵌 `sing-box` (v1.14.x) 官方核心，采用 **`VLESS + Reality + XTLS-Vision`** 抗封锁协议与 **「双节点 URLTest 自动测速 + 绕过中国大陆智能分流」** 架构。
* **双节点智能路由目标**：
  * 身处 **尼日利亚** 时，`urltest` 自动测速命中低延迟 **欧洲节点（如 GCP 伦敦 `europe-west2`）**；
  * 身处 **中国大陆** 时，`urltest` 自动测速命中低延迟 **亚太节点（如首尔 / 台湾 / 东京）**，且中国大陆流量（飞书、钉钉、微信、金蝶国内版、国内网银）自动直连不绕路。

## 2. 仓库目录结构规划

```
VPN/
├── SPEC.md                           # 「天泉连接」项目工程规格书（本文件）
├── pubspec.yaml                      # Flutter 工程配置 (name: tianquan_connect)
├── server/
│   └── deploy_reality_node.sh        # Ubuntu 服务器端 sing-box VLESS-Reality 一键部署与生成导入链接脚本
├── assets/
│   ├── icon/                         # 「天泉连接」品牌应用图标与托盘状态图标
│   └── rules/                        # 预置离线兜底规则集（geosite-cn.srs, geoip-cn.srs）
├── lib/                              # Flutter 跨平台客户端源码
│   ├── main.dart                     # 应用入口、「天泉连接」窗口标题与深色极简主题初始化
│   ├── models/
│   │   └── node_config.dart          # VLESS-Reality 节点数据模型与 vless:// URI 解析器
│   ├── services/
│   │   ├── config_generator.dart     # sing-box 1.14+ 标准 JSON 配置生成器
│   │   ├── clash_api_client.dart     # 本地 Clash REST API (127.0.0.1:19090) 测速、流量与热切换通信
│   │   ├── vpn_engine_windows.dart   # Windows 子进程托管、系统代理 (WinINet) / TUN 切换与托盘控制
│   │   └── vpn_engine_android.dart   # Android MethodChannel / EventChannel 桥接调用
│   └── ui/
│       ├── home_screen.dart          # 「天泉连接」主控大开关、当前命中节点延迟卡片、上下行速率与分流胶囊
│       ├── nodes_screen.dart         # 双节点粘贴导入 / 扫码导入 / 自动择优与手动锁定
│       └── settings_screen.dart      # MTU 调节（默认 1360）、代理模式切换、分应用代理与运行日志
├── android/                          # Android 原生工程 (applicationId: "com.tianquan.connect", android:label="天泉连接")
├── windows/                          # Windows 桌面端原生壳工程 (ProductName: "天泉连接", Binary: "TianQuanConnect.exe")
└── .github/
    └── workflows/
        └── build-release.yml         # GitHub Actions 云端自动编译天泉连接 Windows (.exe/.zip) 与 Android (.apk)
```

## 3. 技术栈与双端运行机制

* **UI 框架**：Flutter 3.24+（单代码库同时适配 Windows 桌面小窗口 `400x680` 固定比例与 Android 手机竖屏自适应，顶部品牌栏显示 **「天泉连接 · TianQuan Connect」**，采用深色科技极简风）。
* **Windows 桌面端运行时**：
  * 主程序可执行文件命名为 `TianQuanConnect.exe`，随安装包附带官方校验过的 `sing-box.exe` 核心（由 GitHub Actions 构建脚本从 `SagerNet/sing-box` 官方 Release 自动拉取放入产物目录）。
  * Dart 通过子进程启动并守护 `sing-box run -c config.json`，应用退出时确保清理子进程并恢复系统代理注册表状态。
  * 支持两种代理模式：
    1. **系统代理模式（System Proxy，默认）**：无需 UAC 管理员弹窗，启动本地 `mixed` 入站端口（如 `127.0.0.1:17890`）并自动配置 Windows 系统代理；
    2. **TUN 全局虚拟网卡模式**：按需请求管理员权限启用 `tun` 入站（虚拟网卡接口名设为 `TianQuan-TUN`），接管非浏览器命令行与全局应用流量。
  * 支持最小化到 Windows 系统托盘（托盘图标提示：`天泉连接 - 已连接 / 未连接`，右键菜单支持快速开关与退出）及开机自启开关。
* **Android 手机端运行时**：
  * Android 系统 VPN 授权弹窗与通知栏常驻服务标题显示为 **「天泉连接」**。
  * 使用原生 Kotlin `VpnService` 桥接 `sing-box` Android 核心库（集成官方 `libbox.aar` 或成熟的开源 Flutter 桥接方案），通过 `MethodChannel` 与 `EventChannel` 向 Flutter 同步连接状态与流量。
  * **尼日利亚 4G/5G 移动弱网专项优化**：TUN 接口 `mtu` 默认锁定为 **`1360`**（可在设置中调整 `1280~1500`），开启 `auto_route: true` 与 `strict_route: true`，解决跨国基站移动网络分片丢包导致的“连上 VPN 却刷不出图”问题。

## 4. 核心功能与极简三屏交互

1. **主控首页（Home）**：
   * **顶部品牌状态栏**：显示 **「天泉连接」** Logo 与安全状态徽标。
   * **一键连接大按钮**：居中显示未连接 / 连接中 / 天泉加密保护中，以及本次连接持续时长。
   * **当前命中节点卡片**：通过本地 Clash API (`127.0.0.1:19090`) 实时读取并展示 `auto-best` 自动选中的节点（如 `🇬🇧 天泉-欧洲伦敦 112ms` 或 `🇰🇷 天泉-亚太首尔 56ms`），右侧提供「一键重测延迟」按钮。
   * **实时速率与分流胶囊**：底部展示实时 `↑ 上传` / `↓ 下载` 网速；提供一键切换胶囊按钮：**`智能分流（绕过大陆）`**（默认）与 **`全局代理`**。
2. **节点管理页（Nodes）**：
   * 支持直接从剪贴板一键粘贴一条或多条 `vless://` Reality 分享链接（兼容 `3x-ui` 面板链接及本仓库 `server/deploy_reality_node.sh` 生成的链接），自动解析 `uuid`、`server`、`port`、`pbk` (PublicKey)、`sid` (ShortId)、`sni`、`fp` 及节点备注名称（`#备注`）并持久化保存在本地存储中。
   * 移动端额外支持摄像头扫描二维码导入节点。
   * 顶部默认选中 **「⚡ 双节点自动测速择优」**，也允许临时手动点击锁定单节点。
3. **设置与诊断页（Settings）**：
   * **MTU 设置**：默认 `1360`。
   * **平台专属项**：Windows 端显示「系统代理 / TUN 模式切换」与「关闭面板最小化到托盘」；Android 端显示「分应用绕过（排除指定国内办公 App）」。
   * **日志诊断与关于**：内置实时核心日志滚动视图、「一键复制排障日志」按钮及「天泉连接 v1.0.0」版本信息。

## 5. `sing-box` v1.14+ 标准配置生成规范

`config_generator.dart` 生成的运行配置必须严格遵循 **`sing-box 1.14+`** 最新规范（**严禁使用已废弃的旧版 `geosite`/`geoip` 字段及旧版 DNS 规则格式**）：

* **DNS 防污染分流**：
  * 国内域名匹配 `geosite-cn` 规则集走阿里/腾讯纯 IP DNS（`223.5.5.5`，通过 `direct` 出站）；
  * 海外域名走加密 DoH（`https://1.1.1.1/dns-query`，通过 `proxy-select` 代理出站，彻底杜绝国内 DNS 抢答污染）。
* **Outbounds 出站拓扑**：
  1. `proxy-select` (`type: "selector"`, `outbounds: ["auto-best", ...所有已导入节点tag]`, `default: "auto-best"`)
  2. `auto-best` (`type: "urltest"`, `outbounds: [...所有已导入节点tag]`, `url: "https://www.gstatic.com/generate_204"`, `interval: "3m"`, `tolerance: 50`, `idle_timeout: "30m"`)
  3. 各具体节点 (`type: "vless"`, `flow: "xtls-rprx-vision"`, `packet_encoding: "xudp"`, `tls: { enabled: true, server_name: sni, utls: { enabled: true, fingerprint: "chrome" }, reality: { enabled: true, public_key: pbk, short_id: sid } }`)
  4. `direct` (`type: "direct"`)
* **Route 路由与防环路**：
  * 必须开启 `"auto_detect_interface": true` 防止 TUN 路由死循环。
  * 使用官方二进制规则集 `.srs`（`geosite-cn.srs` 与 `geoip-cn.srs`）：安装包 `assets/rules/` 内必须预置一份离线兜底 `.srs` 文件并在首次启动时释放到本地 `TianQuanConnect` 配置目录，彻底避免在中国大陆首次打开软件时因无法访问 GitHub 而拉不到分流规则。
  * 在「智能分流」模式下：局域网私有 IP (`"ip_is_private": true`) 及命中 `geosite-cn` / `geoip-cn` 的流量执行 `"action": "route", "outbound": "direct"`；其余全球流量 `final` 走 `"proxy-select"`。
  * 在「全局代理」模式下：仅局域网私有 IP 走 `direct`，其余全部流量 `final` 走 `"proxy-select"`。
* **Experimental 本地控制接口**：
  * 启用 `clash_api` 监听 `127.0.0.1:19090`（每次启动动态生成随机 `secret` Token），供 Flutter UI 轮询网速、节点延迟并热切换模式。

## 6. 服务器端配套一键部署脚本（`server/deploy_reality_node.sh`）

提供一个可在全新 Ubuntu 22.04 / 24.04 LTS（如 GCP 伦敦 `europe-west2` 与 GCP 亚太/腾讯云首尔）上以 root 运行的幂等 Bash 脚本：

1. 启动前先检测 `443` 端口是否已被 Nginx/Caddy 等现有业务占用；若占用则给出醒目警告并允许用户自定义空闲端口（绝不粗暴覆盖现有网站业务）。
2. 自动安装官方最新稳定版 `sing-box` 并配置 `systemd` 开机自启服务，同时开启 Linux `BBR` 拥塞控制优化跨洲吞吐率。
3. 自动生成随机 `UUID`、`Reality X25519 公私钥对`、`8位十六进制 ShortId`，默认伪装 SNI 设为 `www.microsoft.com`（支持参数自定义节点别名，如 `--name "天泉-伦敦节点"` 或 `--name "天泉-首尔节点"`）。
4. 部署完成后在终端清晰打印出带「天泉」节点备注的标准 **`vless://...#天泉-XX节点` Reality 分享链接**，可直接复制粘贴进「天泉连接」Windows / Android 客户端完成配对。

## 7. 云端自动化打包交付（GitHub Actions）

编写 `.github/workflows/build-release.yml`，确保本地电脑无需安装庞大的 Visual Studio C++ 与 Android NDK 环境即可云端出包：

* 触发条件：推送至 `main` 分支、手动 `workflow_dispatch` 或推送 `v*` 标签。
* 并行构建任务：
  1. **`build-windows` (`windows-latest`)**：配置 Flutter 环境，自动下载最新 `sing-box` Windows amd64 核心二进制与最新 `geosite-cn.srs` / `geoip-cn.srs` 离线规则集，执行 `flutter build windows --release`，打包产出免安装便携版 **`天泉连接-Windows-Portable.zip`**（及安装包 **`TianQuan-Connect-Setup.exe`**）。
  2. **`build-android` (`ubuntu-latest`)**：配置 JDK 17 + Flutter + Android SDK/Go 环境，拉取或构建 `libbox.aar` 及离线 `.srs` 规则集，执行 `flutter build apk --release --split-per-abi`，产出主流安卓手机直接可装的 **`天泉连接-Android-arm64-v8a.apk`**。
* 构建完成后自动上传至 **Actions Artifacts**（若为 `v*` 标签则同步自动发布至 **GitHub Releases**）。