#!/bin/sh
# Chạy trong container postgres:17-alpine (pg_dump 17 đọc được Supabase PG17), cùng mạng với DB NAS.
# Không in bí mật ra log.
set -eu
strip() { v=$(printf %s "$1" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'); v=${v#\"}; v=${v%\"}; v=${v#\'}; v=${v%\'}; printf %s "$v"; }
SRC=$(strip "${SRC_DB_URL:?thiếu SRC_DB_URL}")
SURL=$(strip "${SUPABASE_URL:?thiếu SUPABASE_URL}"); SURL=${SURL%/}
KEY=$(strip "${SUPABASE_SERVICE_KEY:?thiếu SUPABASE_SERVICE_KEY}")
DST="postgresql://postgres:${POSTGRES_PASSWORD}@db:5432/material"
export PGCONNECT_TIMEOUT=20
REPORT=/out/report.txt
BUCKETS="'attachments','tracking-imports','contract-files'"
TAB=$(printf '\t')
log() { echo "[$(date +%H:%M:%S)] $*"; }

apk add --no-cache curl >/dev/null

log "Kiểm tra kết nối"
psql "$SRC" -Atqc "select 1" >/dev/null || { echo "Không kết nối được Supabase (SRC_DB_URL)"; exit 10; }
psql "$DST" -Atqc "select 1" >/dev/null || { echo "Không kết nối được DB NAS"; exit 11; }

log "1/6 Xuất dữ liệu Supabase"
pg_dump "$SRC" --data-only --schema=public --no-owner --no-privileges --no-comments -f /tmp/public.sql
sed -i '/^SET transaction_timeout/d' /tmp/public.sql
psql "$SRC" -qc "\copy (select instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, last_sign_in_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, coalesce(confirmation_token, ''), coalesce(email_change, ''),
  coalesce(email_change_token_new, ''), coalesce(recovery_token, ''), banned_until
  from auth.users where deleted_at is null) to '/tmp/users.copy'"
psql "$SRC" -qc "\copy (select id, bucket_id, name, owner, metadata, created_at from storage.objects
  where bucket_id in ($BUCKETS)) to '/tmp/objects.copy'"
psql "$SRC" -AtqF "$TAB" -c "select bucket_id, name, coalesce(metadata->>'size', ''), coalesce(replace(metadata->>'eTag', '\"', ''), '')
  from storage.objects where bucket_id in ($BUCKETS) order by 1, 2" > /tmp/files.tsv

log "2/6 Làm sạch DB NAS (chưa dùng thật)"
psql "$DST" -v ON_ERROR_STOP=1 -q <<'SQL'
begin;
set session_replication_role = replica;
do $$ begin
  execute (select 'truncate ' || string_agg(format('public.%I', tablename), ', ') || ' restart identity cascade'
           from pg_tables where schemaname = 'public');
end $$;
delete from storage.objects;
delete from auth.login_failures;
delete from auth.identities;
delete from auth.users;
commit;
SQL

log "3/6 Nạp tài khoản, dữ liệu, siêu dữ liệu file"
export PGOPTIONS="-c session_replication_role=replica"
psql "$DST" -v ON_ERROR_STOP=1 -qc "\copy auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  last_sign_in_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at, confirmation_token, email_change,
  email_change_token_new, recovery_token, banned_until) from '/tmp/users.copy'"
psql "$DST" -v ON_ERROR_STOP=1 -q --single-transaction -f /tmp/public.sql >/dev/null
psql "$DST" -v ON_ERROR_STOP=1 -qc "\copy storage.objects (id, bucket_id, name, owner, metadata, created_at) from '/tmp/objects.copy'"
unset PGOPTIONS
psql "$DST" -qc "notify pgrst, 'reload schema'"

log "4/6 Tải file từ Supabase Storage"
urlpath() { # mã hoá từng đoạn, giữ dấu /
  printf %s "$1" | awk 'BEGIN{for(i=0;i<256;i++)ord[sprintf("%c",i)]=i}
    {n=split($0,s,"/");out="";for(k=1;k<=n;k++){e="";L=length(s[k]);for(j=1;j<=L;j++){c=substr(s[k],j,1);
     if(c~/[A-Za-z0-9._~-]/)e=e c;else e=e sprintf("%%%02X",ord[c])}out=out (k>1?"/":"") e}printf "%s",out}'
}
AUTH="Authorization: Bearer $KEY"
case "$KEY" in
  sb_secret_*) AUTH="X-No-Auth: 1"; echo "   Loại key: sb_secret (dài ${#KEY})";;
  sb_publishable_*) echo "   CẢNH BÁO: đang dùng key publishable — cần Secret key / service_role";;
  eyJ*) role=$(printf %s "$KEY" | cut -d. -f2 | tr '_-' '/+' | awk '{l=length($0)%4; if(l==2)$0=$0"=="; else if(l==3)$0=$0"="; print}' | base64 -d 2>/dev/null | sed -n 's/.*"role":"\([a-z_]*\)".*/\1/p')
        echo "   Loại key: JWT, role=${role:-?} (dài ${#KEY})";;
  *) echo "   CẢNH BÁO: không nhận ra định dạng key (dài ${#KEY})";;
esac
firsterr=1
got=0; skip=0; bad=0; failn=0
while IFS="$TAB" read -r b n size etag; do
  case "/$n/" in */../*|*/./*|*//*|*\\*) echo "  BỎ QUA đường dẫn lạ: $b/$n"; bad=$((bad + 1)); continue;; esac
  dest="/files/$b/$n"
  if [ -f "$dest" ] && [ -n "$size" ] && [ "$(stat -c %s "$dest")" = "$size" ]; then skip=$((skip + 1)); continue; fi
  mkdir -p "$(dirname "$dest")"
  code=$(curl -sS --retry 3 -o "$dest.part" -w '%{http_code}' -H "apikey: $KEY" -H "$AUTH" \
       "$SURL/storage/v1/object/authenticated/$b/$(urlpath "$n")" || echo 000)
  if [ "$code" = "200" ]; then
    mv "$dest.part" "$dest"; got=$((got + 1))
  else
    if [ $firsterr = 1 ]; then echo "   Phản hồi lỗi đầu tiên (HTTP $code): $(head -c 300 "$dest.part" 2>/dev/null)"; firsterr=0; fi
    rm -f "$dest.part"; echo "  KHÔNG TẢI ĐƯỢC ($code): $b/$n"; failn=$((failn + 1))
  fi
done < /tmp/files.tsv
log "   tải mới $got, đã có $skip, lỗi $failn, bỏ qua $bad"

log "5/6 Đối soát"
{
  echo "ĐỐI SOÁT SUPABASE → NAS  $(date '+%d/%m/%Y %H:%M')"
  echo ""
  printf '%-34s %8s %8s  %s\n' "Bảng" "Supabase" "NAS" "Nội dung"
  mism=0
  for t in $(psql "$DST" -Atqc "select tablename from pg_tables where schemaname = 'public' order by 1"); do
    q="set timezone = 'UTC'; set datestyle = 'ISO, YMD'; set extra_float_digits = 1;
       select count(*) || ' ' || coalesce(md5(string_agg(x::text, E'\n' order by x::text collate \"C\")), '-') from public.\"$t\" x"
    s=$(psql "$SRC" -Atq -c "$q" | tail -n1); d=$(psql "$DST" -Atq -c "$q" | tail -n1)
    sc=${s%% *}; dc=${d%% *}
    if [ "$s" = "$d" ]; then st="khớp"; else st="LỆCH"; mism=$((mism + 1)); fi
    printf '%-34s %8s %8s  %s\n' "$t" "$sc" "$dc" "$st"
  done
  echo ""
  su=$(psql "$SRC" -Atqc "select count(*) from auth.users where deleted_at is null")
  sdel=$(psql "$SRC" -Atqc "select count(*) from auth.users where deleted_at is not null")
  du=$(psql "$DST" -Atqc "select count(*) from auth.users")
  echo "Tài khoản: Supabase $su (đã xoá mềm, không chép: $sdel) — NAS $du"
  so=$(wc -l < /tmp/files.tsv | tr -d ' ')
  do_=$(psql "$DST" -Atqc "select count(*) from storage.objects")
  echo "Siêu dữ liệu file: Supabase $so — NAS $do_"
  okf=0; badf=0; bytes=0
  while IFS="$TAB" read -r b n size etag; do
    f="/files/$b/$n"
    if [ ! -f "$f" ]; then badf=$((badf + 1)); echo "  thiếu file: $b/$n"; continue; fi
    fs=$(stat -c %s "$f")
    if [ -n "$size" ] && [ "$fs" != "$size" ]; then badf=$((badf + 1)); echo "  sai dung lượng: $b/$n"; continue; fi
    if printf %s "$etag" | grep -qE '^[0-9a-f]{32}$' && [ "$(md5sum "$f" | cut -d' ' -f1)" != "$etag" ]; then
      badf=$((badf + 1)); echo "  sai MD5: $b/$n"; continue; fi
    okf=$((okf + 1)); bytes=$((bytes + fs))
  done < /tmp/files.tsv
  echo "File trên NAS: đúng $okf / $so (tổng $bytes byte), lỗi $badf"
  echo ""
  if [ $mism -eq 0 ] && [ "$su" = "$du" ] && [ "$so" = "$do_" ] && [ $badf -eq 0 ]; then
    echo "KẾT LUẬN: KHỚP TOÀN BỘ"
  else
    echo "KẾT LUẬN: CÒN LỆCH — xem các dòng trên"
  fi
} > "$REPORT"
cat "$REPORT"

log "6/6 Xong"
grep -q "KHỚP TOÀN BỘ" "$REPORT"
