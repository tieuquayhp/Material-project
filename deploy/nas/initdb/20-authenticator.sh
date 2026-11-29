#!/bin/sh
# Đặt mật khẩu role authenticator (PostgREST dùng để kết nối) từ biến môi trường — chạy một lần khi khởi tạo DB.
set -e
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v pw="$AUTHENTICATOR_PASSWORD" <<'SQL'
alter role authenticator with login password :'pw';
SQL
