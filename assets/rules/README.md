# 离线分流规则集目录

本目录存放 `sing-box` 二进制规则集（`.srs`），随 Windows 与 Android 安装包内置，客户端首次启动会自动释放至本地 `TianQuanConnect` 配置目录，确保在中国大陆首次打开软件时无需访问 GitHub 即可立即完成智能分流：

- `geosite-cn.srs`：来源于 `SagerNet/sing-geosite` (`rule-set` 分支)
- `geoip-cn.srs`：来源于 `SagerNet/sing-geoip` (`rule-set` 分支)

GitHub Actions 云端打包流程在每次构建前都会自动拉取官方最新 `.srs` 二进制文件并校验完整性后打入产物包。
