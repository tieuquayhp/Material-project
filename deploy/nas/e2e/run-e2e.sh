#!/bin/sh
# Chạy E2E trên NAS (DSM Task Scheduler, quyền root).
# Tải nhánh về thư mục mới theo thời gian, dựng stack material-e2e, chạy Playwright, gỡ stack.
# Kết quả: $ROOT/runs/<thời gian>/src/deploy/nas/e2e/out/{compose.log,exit,e2e.json}
#          và $ROOT/latest.txt trỏ tới lần chạy mới nhất.
set -u
ROOT="${ROOT:-/volume1/docker/material-e2e}"
BRANCH="${BRANCH:-003-tu-host-postgres}"
URL="https://codeload.github.com/tieuquayhp/Material-project/tar.gz/refs/heads/$BRANCH"

RUN="$ROOT/runs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN/src"
echo "$RUN" > "$ROOT/latest.txt"
cd "$RUN" || exit 1

if command -v curl >/dev/null 2>&1; then curl -fsSL "$URL" -o src.tgz; else wget -qO src.tgz "$URL"; fi
tar xzf src.tgz --strip-components=1 -C src || { echo "tải nhánh lỗi" > "$RUN/error.txt"; exit 1; }

E2E="$RUN/src/deploy/nas/e2e"
mkdir -p "$E2E/out"
cd "$E2E" || exit 1
docker compose -p material-e2e up --build --abort-on-container-exit --exit-code-from runner > out/compose.log 2>&1
echo $? > out/exit
docker compose -p material-e2e logs --no-color > out/all-services.log 2>&1
docker compose -p material-e2e down -v >> out/compose.log 2>&1
cp out/exit "$RUN/exit"
