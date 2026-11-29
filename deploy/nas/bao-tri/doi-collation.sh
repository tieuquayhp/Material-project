#!/bin/sh
# Đổi DB "material" sang sắp xếp ICU (en-US, giống Supabase) thay cho thứ tự byte của Postgres Alpine.
# Cách làm: dump nguyên DB → đổi tên DB cũ thành material_cu_<TS> (giữ làm dự phòng, không xoá)
#           → tạo lại "material" với LOCALE_PROVIDER icu từ bản dump → so số dòng từng bảng → bật lại app.
# Lỗi ở bất kỳ bước nào sau khi đổi tên: xoá DB mới dở dang, trả tên DB cũ, bật lại app.
set -u
DATA_DIR="${DATA_DIR:-/volume1/docker/material-project-data}"
TS="${TS:-$(date +%Y%m%d-%H%M%S)}"
ICU="${ICU_LOCALE:-en-US}"
DB=material-db; OLD="material_cu_$(echo "$TS" | tr -d -)"
BK="$DATA_DIR/backup"; PLAIN="$BK/collation-$TS.sql"
log() { echo "[$(date +%H:%M:%S)] $*"; }
q() { docker exec -i "$DB" psql -U postgres -d "${2:-postgres}" -v ON_ERROR_STOP=1 -Atqc "$1"; }
start_app() { docker start material-rest material-project >/dev/null && log "Đã bật lại rest + app"; }

mkdir -p "$BK" && chmod 700 "$BK"
log "Kiểm tra"
prov=$(q "select datlocprovider from pg_database where datname='material'") || { log "không đọc được DB"; exit 2; }
[ "$prov" = "i" ] && { log "DB đã dùng ICU — không cần đổi"; exit 0; }
n=$(q "select count(*) from pg_collation where collprovider='i' and collname like 'en-US%'")
[ "${n:-0}" -gt 0 ] || { log "Postgres không có ICU — dừng"; exit 3; }

log "Dừng rest + app (site tạm gián đoạn)"
docker stop material-project material-rest >/dev/null || { start_app; exit 4; }

log "Dump DB (định dạng SQL, kèm CREATE DATABASE)"
docker exec "$DB" pg_dump -U postgres -d material --create > "$PLAIN.part" || { start_app; log "dump lỗi"; exit 5; }
c=$(grep -c "^CREATE DATABASE material WITH " "$PLAIN.part")
[ "$c" = "1" ] || { start_app; log "không thấy đúng 1 dòng CREATE DATABASE (thấy $c)"; exit 6; }
sed -i "s/^CREATE DATABASE material WITH .*;\$/CREATE DATABASE material WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = icu LOCALE = 'C' ICU_LOCALE = '$ICU';/" "$PLAIN.part"
grep -q "LOCALE_PROVIDER = icu" "$PLAIN.part" || { start_app; log "sửa CREATE DATABASE thất bại"; exit 7; }
mv "$PLAIN.part" "$PLAIN" && chmod 600 "$PLAIN"

# số dòng từng bảng public trước khi đổi
counts() {
  for t in $(q "select tablename from pg_tables where schemaname='public' order by 1" "$1"); do
    echo "$t $(q "select count(*) from public.\"$t\"" "$1")"
  done
  for t in auth.users storage.objects; do echo "$t $(q "select count(*) from $t" "$1")"; done
}
counts material > "$BK/collation-$TS.truoc.txt" || { start_app; exit 8; }

rollback() {
  log "QUAY LẠI DB cũ"
  q "select pg_terminate_backend(pid) from pg_stat_activity where datname='material' and pid<>pg_backend_pid()" >/dev/null 2>&1
  q "drop database if exists material" >/dev/null 2>&1
  q "alter database $OLD rename to material" && log "Đã trả tên DB cũ"
  start_app
}

log "Đổi tên DB cũ → $OLD"
q "select pg_terminate_backend(pid) from pg_stat_activity where datname='material' and pid<>pg_backend_pid()" >/dev/null
q "alter database material rename to $OLD" || { start_app; log "đổi tên lỗi"; exit 9; }

log "Tạo lại DB material (ICU $ICU) từ bản dump"
docker exec -i "$DB" psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q < "$PLAIN" || { rollback; exit 10; }
[ "$(q "select datlocprovider from pg_database where datname='material'")" = "i" ] || { rollback; exit 11; }

counts material > "$BK/collation-$TS.sau.txt" || { rollback; exit 12; }
if ! cmp -s "$BK/collation-$TS.truoc.txt" "$BK/collation-$TS.sau.txt"; then
  diff "$BK/collation-$TS.truoc.txt" "$BK/collation-$TS.sau.txt"; log "số dòng lệch"; rollback; exit 13
fi
log "Số dòng $(wc -l < "$BK/collation-$TS.sau.txt") bảng khớp trước/sau"

start_app
q "notify pgrst, 'reload schema'" material >/dev/null 2>&1
i=0; ok=0
while [ $i -lt 24 ]; do
  c=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/dang-nhap || true)
  [ "$c" = "200" ] && { ok=1; break; }; i=$((i + 1)); sleep 5
done
[ $ok = 1 ] || { log "app không phản hồi sau khi đổi"; docker stop material-project material-rest >/dev/null; rollback; exit 14; }
log "XONG: DB material dùng ICU $ICU; DB cũ giữ lại tên $OLD; bản dump $PLAIN"
