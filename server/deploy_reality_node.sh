#!/usr/bin/env bash
# ==============================================================================
# 天泉连接 (TianQuan Connect) — Ubuntu 服务端 sing-box VLESS-Reality 一键部署脚本
# 适用系统: Ubuntu 22.04 / 24.04 LTS (amd64 / arm64), 需以 root 身份运行
# 底层核心: SagerNet/sing-box v1.14.9 (VLESS + Reality + XTLS-Vision)
# ==============================================================================
set -euo pipefail

SING_BOX_VERSION="1.14.9"
LISTEN_PORT="443"
SNI_DOMAIN="www.microsoft.com"
NODE_NAME="天泉-节点"
SERVER_HOST=""
RESET_CREDENTIALS=false
NON_INTERACTIVE=false

CONFIG_DIR="/etc/sing-box"
CONFIG_FILE="${CONFIG_DIR}/config.json"
STATE_FILE="${CONFIG_DIR}/tianquan-node.env"
LINK_FILE="${CONFIG_DIR}/tianquan-share-link.txt"
SERVICE_FILE="/etc/systemd/system/sing-box.service"
BIN_PATH="/usr/local/bin/sing-box"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

log_info()  { echo -e "${CYAN}[天泉部署]${NC} $*"; }
log_ok()    { echo -e "${GREEN}[成功]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[警告]${NC} $*"; }
log_err()   { echo -e "${RED}[错误]${NC} $*" >&2; }

usage() {
  cat <<'EOF'
用法:
  sudo bash deploy_reality_node.sh [选项]

选项:
  --name <节点别名>       自定义节点备注名，如 "天泉-伦敦节点" 或 "天泉-首尔节点" (默认: 天泉-节点)
  --port <端口号>         监听端口，默认 443（若已被占用将告警并允许改用空闲端口）
  --sni <伪装域名>        Reality 伪装 SNI 域名 (默认: www.microsoft.com)
  --host <IP或域名>       显式指定写入分享链接的公网 IP 或域名（默认自动探测公网 IPv4）
  --version <版本号>      指定 sing-box 版本 (默认: 1.14.9)
  --reset                 强制重新生成 UUID / Reality 公私钥 / ShortId（默认幂等复用已有凭证）
  --non-interactive       非交互模式（若端口冲突则直接退出报错，不阻塞等待输入）
  -h, --help              显示此帮助信息

示例:
  sudo bash deploy_reality_node.sh --name "天泉-欧洲伦敦"
  sudo bash deploy_reality_node.sh --name "天泉-亚太首尔" --port 8443
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name)
        NODE_NAME="${2:?--name 缺少参数}"
        shift 2
        ;;
      --port)
        LISTEN_PORT="${2:?--port 缺少参数}"
        shift 2
        ;;
      --sni)
        SNI_DOMAIN="${2:?--sni 缺少参数}"
        shift 2
        ;;
      --host)
        SERVER_HOST="${2:?--host 缺少参数}"
        shift 2
        ;;
      --version)
        SING_BOX_VERSION="${2:?--version 缺少参数}"
        shift 2
        ;;
      --reset)
        RESET_CREDENTIALS=true
        shift
        ;;
      --non-interactive)
        NON_INTERACTIVE=true
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        log_err "未知参数: $1"
        usage
        exit 1
        ;;
    esac
  done
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log_err "请使用 root 权限运行此脚本（例如: sudo bash $0）"
    exit 1
  fi
}

validate_port() {
  local p="$1"
  if [[ ! "${p}" =~ ^[0-9]+$ ]] || (( p < 1 || p > 65535 )); then
    return 1
  fi
  return 0
}

install_dependencies() {
  local missing=()
  for cmd in curl tar openssl ss; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
      missing+=("${cmd}")
    fi
  done

  if [[ ${#missing[@]} -gt 0 ]]; then
    log_info "正在安装基础依赖: ${missing[*]}"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq curl tar openssl iproute2 ca-certificates
  fi
}

check_port_availability() {
  while true; do
    if ! validate_port "${LISTEN_PORT}"; then
      log_err "端口无效: ${LISTEN_PORT}（须为 1~65535 整数）"
      if [[ "${NON_INTERACTIVE}" == "true" ]]; then
        exit 1
      fi
      read -r -p "请输入新的监听端口 (例如 8443): " LISTEN_PORT
      continue
    fi

    local occupant
    occupant="$(ss -H -tlnp "sport = :${LISTEN_PORT}" 2>/dev/null || true)"

    if [[ -z "${occupant}" ]]; then
      log_ok "端口 ${LISTEN_PORT}/TCP 空闲可用。"
      return 0
    fi

    # 若占用进程仅为本机 sing-box，说明为幂等重装/更新，允许继续
    if echo "${occupant}" | grep -q '"sing-box"'; then
      log_info "检测到端口 ${LISTEN_PORT}/TCP 正由现有 sing-box 监听，将执行幂等平滑更新。"
      return 0
    fi

    echo ""
    log_warn "======================================================================"
    log_warn "端口 ${LISTEN_PORT}/TCP 已被其他业务进程占用！严禁覆盖现有 Web 服务："
    echo -e "${YELLOW}${occupant}${NC}"
    log_warn "======================================================================"
    echo ""

    if [[ "${NON_INTERACTIVE}" == "true" ]] || [[ ! -t 0 ]]; then
      log_err "非交互模式下检测到端口冲突，请通过 --port 指定空闲端口（例如 --port 8443）后重试。"
      exit 1
    fi

    read -r -p "请输入其他空闲端口（推荐 8443 / 2053 / 2083，输入 q 退出）: " new_port
    if [[ "${new_port}" == "q" || "${new_port}" == "Q" ]]; then
      log_info "已取消部署，现有业务未受任何影响。"
      exit 0
    fi
    LISTEN_PORT="${new_port}"
  done
}

detect_arch() {
  local uname_m
  uname_m="$(uname -m)"
  case "${uname_m}" in
    x86_64|amd64)  echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *)
      log_err "暂不支持的 CPU 架构: ${uname_m}"
      exit 1
      ;;
  esac
}

install_sing_box() {
  local arch
  arch="$(detect_arch)"

  if [[ -x "${BIN_PATH}" ]]; then
    local installed_ver
    installed_ver="$("${BIN_PATH}" version 2>/dev/null | awk '/sing-box version/{print $3}' || true)"
    if [[ "${installed_ver}" == "${SING_BOX_VERSION}" ]]; then
      log_ok "已安装目标版本 sing-box v${SING_BOX_VERSION}，跳过重复下载。"
      return 0
    fi
  fi

  local tarball="sing-box-${SING_BOX_VERSION}-linux-${arch}.tar.gz"
  local url="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/${tarball}"
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "${tmp_dir:-}"' EXIT

  log_info "正在下载官方 sing-box v${SING_BOX_VERSION} (${arch})..."
  if ! curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 --retry-delay 2 \
      -o "${tmp_dir}/${tarball}" "${url}"; then
    log_err "下载 sing-box 失败，请检查服务器网络或稍后重试: ${url}"
    exit 1
  fi

  tar -xzf "${tmp_dir}/${tarball}" -C "${tmp_dir}"
  local extracted_bin="${tmp_dir}/sing-box-${SING_BOX_VERSION}-linux-${arch}/sing-box"
  if [[ ! -f "${extracted_bin}" ]]; then
    log_err "解压产物中未找到 sing-box 二进制文件。"
    exit 1
  fi

  install -m 0755 "${extracted_bin}" "${BIN_PATH}"
  rm -rf "${tmp_dir}"
  trap - EXIT

  log_ok "sing-box 安装完成: $("${BIN_PATH}" version | head -n 1)"
}

enable_bbr() {
  log_info "正在配置 Linux TCP BBR 拥塞控制以优化跨洲链路吞吐率..."
  cat > /etc/sysctl.d/99-tianquan-bbr.conf <<'EOF'
# 天泉连接 — 跨洲高延迟链路 BBR 优化
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
EOF
  sysctl --system >/dev/null 2>&1 || true

  local current_cc
  current_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo unknown)"
  if [[ "${current_cc}" == "bbr" ]]; then
    log_ok "TCP BBR 已启用（当前算法: ${current_cc}）。"
  else
    log_warn "内核可能暂未启用 BBR 模块（当前算法: ${current_cc}），不影响隧道正常运行。"
  fi
}

load_or_generate_credentials() {
  mkdir -p "${CONFIG_DIR}"
  chmod 750 "${CONFIG_DIR}"

  UUID=""
  PRIVATE_KEY=""
  PUBLIC_KEY=""
  SHORT_ID=""

  if [[ "${RESET_CREDENTIALS}" == "false" && -f "${STATE_FILE}" ]]; then
    # shellcheck source=/dev/null
    source "${STATE_FILE}"
    if [[ -n "${UUID:-}" && -n "${PRIVATE_KEY:-}" && -n "${PUBLIC_KEY:-}" && -n "${SHORT_ID:-}" ]]; then
      log_ok "检测到已有天泉节点凭证，保持幂等复用（如需重置请追加 --reset）。"
      return 0
    fi
  fi

  log_info "正在生成全新 UUID、Reality X25519 公私钥对与 8 位十六进制 ShortId..."
  UUID="$("${BIN_PATH}" generate uuid)"

  local keypair_output
  keypair_output="$("${BIN_PATH}" generate reality-keypair)"
  PRIVATE_KEY="$(echo "${keypair_output}" | awk -F': ' '/PrivateKey/{print $2}' | tr -d '[:space:]')"
  PUBLIC_KEY="$(echo "${keypair_output}" | awk -F': ' '/PublicKey/{print $2}' | tr -d '[:space:]')"
  SHORT_ID="$(openssl rand -hex 4)"

  if [[ -z "${UUID}" || -z "${PRIVATE_KEY}" || -z "${PUBLIC_KEY}" || -z "${SHORT_ID}" ]]; then
    log_err "生成 Reality 凭证失败，请检查 sing-box 与 openssl 输出。"
    exit 1
  fi

  cat > "${STATE_FILE}" <<EOF
# 天泉连接服务端 Reality 凭证（严禁外泄 PrivateKey）
UUID="${UUID}"
PRIVATE_KEY="${PRIVATE_KEY}"
PUBLIC_KEY="${PUBLIC_KEY}"
SHORT_ID="${SHORT_ID}"
EOF
  chmod 600 "${STATE_FILE}"
  log_ok "节点凭证已安全落盘至 ${STATE_FILE}（权限 600）。"
}

write_sing_box_config() {
  log_info "正在写入 sing-box v1.14+ 服务端配置: ${CONFIG_FILE}"
  cat > "${CONFIG_FILE}" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless-reality-in",
      "listen": "::",
      "listen_port": ${LISTEN_PORT},
      "users": [
        {
          "name": "tianquan",
          "uuid": "${UUID}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "${SNI_DOMAIN}",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "${SNI_DOMAIN}",
            "server_port": 443
          },
          "private_key": "${PRIVATE_KEY}",
          "short_id": [
            "${SHORT_ID}"
          ]
        }
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
  chmod 600 "${CONFIG_FILE}"

  if ! "${BIN_PATH}" check -c "${CONFIG_FILE}"; then
    log_err "sing-box 配置语法校验失败！"
    exit 1
  fi
  log_ok "sing-box 配置校验通过。"
}

setup_systemd_service() {
  log_info "正在配置 systemd 守护服务与开机自启..."
  cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=TianQuan Connect sing-box VLESS-Reality Server
Documentation=https://sing-box.sagernet.org
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
ExecStart=${BIN_PATH} run -c ${CONFIG_FILE}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable sing-box >/dev/null 2>&1
  systemctl restart sing-box

  sleep 1
  if ! systemctl is-active --quiet sing-box; then
    log_err "sing-box 服务启动失败，最近日志如下："
    journalctl -u sing-box -n 25 --no-pager >&2 || true
    exit 1
  fi
  log_ok "sing-box 服务已启动并设为开机自启。"
}

configure_firewall() {
  if command -v ufw >/dev/null 2>&1; then
    if ufw status 2>/dev/null | grep -qi "Status: active"; then
      ufw allow "${LISTEN_PORT}/tcp" comment "TianQuan Connect Reality" >/dev/null 2>&1 || true
      log_ok "已自动在 UFW 防火墙放行 ${LISTEN_PORT}/TCP。"
    fi
  fi
}

detect_public_ip() {
  if [[ -n "${SERVER_HOST}" ]]; then
    echo "${SERVER_HOST}"
    return 0
  fi

  local ip=""
  # 优先尝试 GCP 元数据接口（毫秒级响应）
  ip="$(curl -fsS --connect-timeout 2 --max-time 3 -H 'Metadata-Flavor: Google' \
    'http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip' 2>/dev/null || true)"

  # 兜底公网 IPv4 探测（强制 10 秒超时上限）
  if [[ -z "${ip}" ]]; then
    for endpoint in "https://api4.ipify.org" "https://ipv4.icanhazip.com" "https://ifconfig.me/ip"; do
      ip="$(curl -fsS -4 --connect-timeout 10 --max-time 10 "${endpoint}" 2>/dev/null | tr -d '[:space:]' || true)"
      if [[ -n "${ip}" ]]; then
        break
      fi
    done
  fi

  if [[ -z "${ip}" ]]; then
    log_warn "未能自动探测公网 IPv4，分享链接中将使用占位符 <YOUR_SERVER_IP>，请手动替换为服务器公网 IP。"
    echo "<YOUR_SERVER_IP>"
  else
    echo "${ip}"
  fi
}

url_encode() {
  local raw="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "${raw}"
    return 0
  fi
  # 纯 Bash UTF-8 字节级 URL 编码兜底
  local LC_ALL=C
  local i char hex out=""
  for (( i = 0; i < ${#raw}; i++ )); do
    char="${raw:i:1}"
    case "${char}" in
      [a-zA-Z0-9.~_-]) out+="${char}" ;;
      *)
        printf -v hex '%%%02X' "'${char}"
        out+="${hex}"
        ;;
    esac
  done
  echo "${out}"
}

print_result() {
  local host_ip encoded_name share_link
  host_ip="$(detect_public_ip)"
  encoded_name="$(url_encode "${NODE_NAME}")"
  share_link="vless://${UUID}@${host_ip}:${LISTEN_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI_DOMAIN}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp&headerType=none#${encoded_name}"

  cat > "${LINK_FILE}" <<EOF
${share_link}
EOF
  chmod 600 "${LINK_FILE}"

  echo ""
  echo -e "${GREEN}${BOLD}======================================================================${NC}"
  echo -e "${GREEN}${BOLD}  天泉连接 (TianQuan Connect) 节点部署完成！${NC}"
  echo -e "${GREEN}${BOLD}======================================================================${NC}"
  echo -e "  节点名称 : ${BOLD}${NODE_NAME}${NC}"
  echo -e "  服务器   : ${host_ip}:${LISTEN_PORT}"
  echo -e "  协议栈   : VLESS + Reality + XTLS-Vision (uTLS: chrome)"
  echo -e "  伪装 SNI : ${SNI_DOMAIN}"
  echo -e "  UUID     : ${UUID}"
  echo -e "  PublicKey: ${PUBLIC_KEY}"
  echo -e "  ShortId  : ${SHORT_ID}"
  echo -e "  服务状态 : systemctl status sing-box"
  echo -e "  链接备份 : ${LINK_FILE}"
  echo ""
  echo -e "${CYAN}${BOLD}▼ 请复制以下完整链接，直接粘贴导入「天泉连接」Windows / Android 客户端：${NC}"
  echo ""
  echo -e "${BOLD}${share_link}${NC}"
  echo ""
  echo -e "${YELLOW}[提示] 请确认云厂商防火墙 / 安全组（如 GCP VPC Firewall、腾讯云安全组）已放行 TCP ${LISTEN_PORT} 端口入站流量。${NC}"
  echo -e "${GREEN}${BOLD}======================================================================${NC}"
}

main() {
  parse_args "$@"
  require_root
  install_dependencies
  check_port_availability
  install_sing_box
  enable_bbr
  load_or_generate_credentials
  write_sing_box_config
  setup_systemd_service
  configure_firewall
  print_result
}

main "$@"
