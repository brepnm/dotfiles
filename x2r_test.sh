#!/usr/bin/env bash

set -euo pipefail

XRAY_CONFIG="/usr/local/etc/xray/config.json"
XRAY_PORT="443"
DEST_DOMAIN="microsoft.com"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

require_root() {
    if [[ "$EUID" -ne 0 ]]; then
        error "Запустите скрипт от имени root (sudo)"
        exit 1
    fi
}

install_dependencies() {
    log "Установка зависимостей..."
    apt update -y
    apt install -y curl unzip openssl
}

install_xray() {
    log "Установка или обновление Xray..."
    local gh_host="github.com"
    local gh_path="XTLS/Xray-install/raw/main/install-release.sh"
    curl -fsSL "https://${gh_host}/${gh_path}" -o /tmp/install-xray.sh
    bash /tmp/install-xray.sh install
    rm -f /tmp/install-xray.sh
}

create_config() {
    local uuid="$1"
    local priv_key="$2"
    local short_id="$3"

    log "Создание конфигурации VLESS + Reality..."
    mkdir -p /usr/local/etc/xray

    cat > "$XRAY_CONFIG" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": $XRAY_PORT,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "$uuid",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${DEST_DOMAIN}:443",
          "xver": 0,
          "serverNames": [
            "$DEST_DOMAIN"
          ],
          "privateKey": "$priv_key",
          "shortIds": [
            "$short_id"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ]
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    }
  ]
}
EOF
}

validate_and_start() {
    log "Проверка конфигурации..."
    if xray -test -config "$XRAY_CONFIG"; then
        log "Конфигурация корректна"
    else
        error "Ошибка в конфигурации"
        exit 1
    fi

    systemctl daemon-reload
    systemctl enable xray
    systemctl restart xray
}

main() {
    require_root
    
    if command -v ufw &> /dev/null; then
        ufw delete allow 10000/tcp || true
        ufw allow 443/tcp
        ufw reload
    fi

    install_dependencies
    install_xray

    UUID=$(xray uuid)
    KEYS=$(xray x25519)
    PRIV_KEY=$(echo "$KEYS" | awk -F': ' '/^(PrivateKey|Private key):/ {print $2}' | tr -d '[:space:]')
    PUB_KEY=$(echo "$KEYS" | awk -F': ' '/^(Password|Public key):/ {print $2}' | tr -d '[:space:]')
    SHORT_ID=$(openssl rand -hex 4)

    create_config "$UUID" "$PRIV_KEY" "$SHORT_ID"
    validate_and_start

    local ip_host="api.ipify.org"
    IP=$(curl -fsSL "https://${ip_host}" || echo "YOUR_SERVER_IP")

    echo
    echo "===================================================="
    echo " Xray (VLESS + Reality) успешно установлен"
    echo "===================================================="
    echo "Address (IP) : $IP"
    echo "Port         : $XRAY_PORT"
    echo "UUID         : $UUID"
    echo "Flow         : xtls-rprx-vision"
    echo "Network      : tcp"
    echo "Security     : reality"
    echo "SNI          : $DEST_DOMAIN"
    echo "Fingerprint  : chrome"
    echo "Public Key   : $PUB_KEY"
    echo "Short ID     : $SHORT_ID"
    echo "===================================================="
    echo "Готовая ссылка для импорта в клиент:"
    echo "vless://${UUID}@${IP}:${XRAY_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${DEST_DOMAIN}&fp=chrome&pbk=${PUB_KEY}&sid=${SHORT_ID}&type=tcp#Reality-Server"
    echo "===================================================="
}

main "$@"
