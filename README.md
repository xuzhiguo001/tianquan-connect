# 天泉连接 (TianQuan Connect)

专供个人与天泉团队在【中国大陆】与【尼日利亚】两地无缝访问全球网络的跨平台极简双节点智能分流客户端（Windows 10/11 & Android），底层内嵌官方 `sing-box v1.14.9`，采用 `VLESS + Reality + XTLS-Vision` 协议与双节点自动测速择优架构。

## 1. Ubuntu 服务端一键部署节点

在全新的 Ubuntu 22.04 / 24.04 LTS 服务器上以 `root` 身份执行：

```bash
# 欧洲节点（如 GCP 伦敦 europe-west2，尼日利亚访问低延迟命中）
sudo bash server/deploy_reality_node.sh --name "天泉-欧洲伦敦"

# 亚太节点（如首尔 / 东京 / 台湾，中国大陆访问低延迟命中）
sudo bash server/deploy_reality_node.sh --name "天泉-亚太首尔"
```

* 若 `443` 端口已被 Nginx/Caddy 占用，脚本会自动告警并提示改用空闲端口（如 `--port 8443`），绝不覆盖现有业务。
* 部署完成后终端将打印标准 `vless://...#天泉-XX节点` 分享链接，直接复制到剪贴板粘贴进客户端即可。

## 2. GitHub Actions 云端自动出包（本地零编译环境）

1. 将本仓库推送至 GitHub（主分支 `main`）。
2. 每次推送到 `main`、在 GitHub Actions 页面点击 **Run workflow**，或推送 `v1.0.0` 等版本标签时，云端将自动并行编译：
   * `天泉连接-Windows-Portable.zip`（免安装便携版，已内置 `sing-box.exe` 与离线分流规则）
   * `TianQuan-Connect-Setup.exe`（Windows 安装向导）
   * `天泉连接-Android-arm64-v8a.apk`（已内嵌从 `sing-box v1.14.9` 编译的 `libbox.aar`）
3. 如需为 Android 配置固定长期签名证书，可在仓库 **Settings -> Secrets and variables -> Actions** 中添加：
   * `ANDROID_KEYSTORE_BASE64`
   * `ANDROID_KEY_ALIAS`
   * `ANDROID_KEY_PASSWORD`
   * `ANDROID_STORE_PASSWORD`
   （未配置时流水线会自动生成临时签名密钥兜底，确保直接产出可安装 APK。）

## 3. 客户端快速使用

1. 打开「天泉连接」，进入底部 **节点** 页，点击 **粘贴导入**（Android 端亦支持 **扫码**）导入欧洲与亚太双节点。
2. 默认选中 **双节点自动测速择优**，回到 **连接** 页点击居中电源按钮即可一键连接。
3. 尼日利亚 4G/5G 移动弱网场景下，TUN 默认 `MTU=1360`，可在 **设置** 页按需微调（`1280~1500`）或配置 Android **分应用绕过**。
