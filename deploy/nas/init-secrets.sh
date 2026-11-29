#!/bin/sh
# Tạo file .env chứa bí mật cho stack tự host (chạy một lần trên NAS).
# Không bao giờ ghi đè file .env đã có.
#   DATA_DIR   : thư mục dữ liệu (mặc định /volume1/docker/material-project-data)
#   OLD_COMPOSE: compose cũ trên NAS để lấy TUNNEL_TOKEN (mặc định /volume1/docker/material-project/docker-compose.yml)
set -eu

DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
OLD_COMPOSE="${OLD_COMPOSE:-/volume1/docker/material-project/docker-compose.yml}"
ENV_FILE="$DATA_DIR/.env"

mkdir -p "$DATA_DIR/pg" "$DATA_DIR/files"

if [ -f "$ENV_FILE" ]; then
  echo "Đã có $ENV_FILE — giữ nguyên."
  exit 0
fi

rand() { openssl rand -hex "$1"; }

TUNNEL_TOKEN=""
if [ -f "$OLD_COMPOSE" ]; then
  TUNNEL_TOKEN=$(sed -n 's/.*TUNNEL_TOKEN[=:][[:space:]]*"\{0,1\}\([A-Za-z0-9._=-]*\)"\{0,1\}.*/\1/p' "$OLD_COMPOSE" | head -n1)
fi

umask 077
cat > "$ENV_FILE" <<EOF
DATA_DIR=$DATA_DIR
POSTGRES_PASSWORD=$(rand 24)
AUTHENTICATOR_PASSWORD=$(rand 24)
JWT_SECRET=$(rand 32)
TUNNEL_TOKEN=$TUNNEL_TOKEN
EOF

echo "Đã tạo $ENV_FILE"
[ -n "$TUNNEL_TOKEN" ] || echo "CẢNH BÁO: chưa lấy được TUNNEL_TOKEN — điền tay vào $ENV_FILE"
