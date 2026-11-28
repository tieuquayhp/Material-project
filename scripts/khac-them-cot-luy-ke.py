#!/usr/bin/env python3
# Dùng: python3 scripts/khac-them-cot-luy-ke.py <mẫu Khác sạch chưa có cột lũy kế> <file đầu ra>
# Chèn 2 cột lũy kế (F, G) vào mẫu phiếu Khác ở mức XML để giữ nguyên định dạng, hình vẽ, vùng in.
# Mở mẫu -> dịch các cột từ F sang phải 2 cột -> thêm F/G -> lưu file MỚI (không ghi đè mẫu gốc).
import re, sys, zipfile, os

SRC = sys.argv[1]                  # mẫu đầu vào (.clean.xlsx)
DST = sys.argv[2]                  # file đầu ra
AT, N = 6, 2                       # chèn trước cột F (thứ 6), 2 cột
HEADER_ROW, SUB_ROW, FIRST, LAST = 14, 15, 16, 28
TITLES = ["Lũy kế đến hết kỳ trước", "Lũy kế đến hết kỳ này"]
NEW_WIDTH = 10.5
WIDTHS = {2: 26, 8: 17, 9: 14, 11: 13}   # cột sau khi dịch: B, H (quy cách), I (mục đích), K (ngày)
FOOTER_FROM = 29                   # ô gộp chân phiếu kết thúc ở E thì kéo tới G
SCALE = 72
HEIGHTS = {HEADER_ROW: 36, SUB_ROW: 20}  # tiêu đề cột lũy kế xuống 3 dòng

if not os.path.exists(SRC): sys.exit(f"Không thấy file mẫu: {SRC}")
if os.path.abspath(SRC) == os.path.abspath(DST): sys.exit("File đầu ra phải khác file mẫu")

def col2n(c):
    n = 0
    for ch in c: n = n * 26 + ord(ch) - 64
    return n
def n2col(n):
    s = ""
    while n: n, r = divmod(n - 1, 26); s = chr(65 + r) + s
    return s
def sh(c): n = col2n(c); return n2col(n + N if n >= AT else n)
def shref(m): return sh(m.group(1)) + m.group(2)
REF = re.compile(r"\$?([A-Z]{1,3})\$?(\d+)")

zin = zipfile.ZipFile(SRC)
files = {i.filename: zin.read(i.filename) for i in zin.infolist()}
x = files["xl/worksheets/sheet1.xml"].decode()

def fix_row(m):
    row = m.group(0); r = int(m.group(1))
    if r in HEIGHTS:
        row = re.sub(r'\s(ht|customHeight)="[^"]*"', "", row, count=0)
        row = row.replace(f'<row r="{r}"', f'<row r="{r}" ht="{HEIGHTS[r]}" customHeight="1"', 1)
    row = re.sub(r'spans="(\d+):(\d+)"', lambda s: f'spans="{s.group(1)}:{int(s.group(2)) + N}"', row)
    row = re.sub(r'<c r="([A-Z]+)(\d+)"', lambda c: f'<c r="{sh(c.group(1))}{c.group(2)}"', row)
    def style(col):
        s = re.search(rf'<c r="{col}{r}" s="(\d+)"', m.group(0)); return s.group(1) if s else None
    if r == HEADER_ROW:
        st = style("F"); new = "".join(f'<c r="{n2col(AT + i)}{r}" s="{st}" t="inlineStr"><is><t>{t}</t></is></c>' for i, t in enumerate(TITLES))
    elif r == SUB_ROW:
        st = style("F"); new = "".join(f'<c r="{n2col(AT + i)}{r}" s="{st}"/>' for i in range(N))
    elif FIRST <= r <= LAST:
        st = style("D"); new = "".join(f'<c r="{n2col(AT + i)}{r}" s="{st}"/>' for i in range(N))   # ô số giống cột Yêu cầu
    else:
        st = style("E"); new = "".join(f'<c r="{n2col(AT + i)}{r}" s="{st}"/>' for i in range(N)) if st else ""
    # chèn ô mới ngay sau ô cột E (hoặc trước ô đầu tiên đã dịch)
    pos = re.search(rf'<c r="E{r}"[^>]*?(/>|>.*?</c>)', row, re.S)
    if pos: return row[:pos.end()] + new + row[pos.end():]
    first = re.search(r'<c r="([A-Z]+)\d+"', row)
    if first and col2n(first.group(1)) > AT + N - 1:
        i = first.start(); return row[:i] + new + row[i:]
    return row.replace("</row>", new + "</row>") if new and "<c " not in row else row

x = re.sub(r'<row r="(\d+)".*?</row>', fix_row, x, flags=re.S)

def fix_merge(m):
    a, b = m.group(1).split(":")
    ca, ra = REF.match(a).groups(); cb, rb = REF.match(b).groups()
    na, nb = sh(ca), sh(cb)
    if cb == "E" and int(ra) >= FOOTER_FROM: nb = n2col(AT + N - 1)
    if (ca, cb) == ("F", "F") and int(ra) == HEADER_ROW: pass
    return f'<mergeCell ref="{na}{ra}:{nb}{rb}"/>'
x = re.sub(r'<mergeCell ref="([A-Z0-9:]+)"/>', fix_merge, x)
# dòng "ngày ... tháng ... năm" hẹp đi do chèn cột → gộp rộng thêm một cột về bên trái (H3:K3), chuyển nội dung sang H3
x = x.replace('<mergeCell ref="I3:K3"/>', '<mergeCell ref="H3:K3"/>')
m3 = re.search(r'<c r="I3"( s="\d+")? t="inlineStr">(.*?)</c>', x, re.S)
x = re.sub(r'<c r="H3"[^>]*?/>', lambda _: f'<c r="H3"{m3.group(1) or ""} t="inlineStr">{m3.group(2)}</c>', x, count=1)
x = x.replace(m3.group(0), f'<c r="I3"{m3.group(1) or ""}/>')
x += ""
merges = "".join(f'<mergeCell ref="{n2col(AT + i)}{HEADER_ROW}:{n2col(AT + i)}{SUB_ROW}"/>' for i in range(N))
x = re.sub(r'<mergeCells count="(\d+)">', lambda m: f'<mergeCells count="{int(m.group(1)) + N}">' + merges, x)

def fix_cols(m):
    out = []
    for c in re.finditer(r'<col ([^>]*)/>', m.group(1)):
        a = c.group(1)
        lo, hi = int(re.search(r'min="(\d+)"', a).group(1)), int(re.search(r'max="(\d+)"', a).group(1))
        if lo >= AT: lo += N
        if hi >= AT and hi < 16384: hi += N
        a = re.sub(r'min="\d+"', f'min="{lo}"', a); a = re.sub(r'max="\d+"', f'max="{hi}"', a)
        if lo in WIDTHS and lo == hi: a = re.sub(r'width="[\d.]+"', f'width="{WIDTHS[lo]}"', a)
        if lo == AT + N:
            out.extend(f'<col min="{AT + i}" max="{AT + i}" width="{NEW_WIDTH}" style="2" customWidth="1"/>' for i in range(N))
        out.append(f"<col {a}/>")
    return "<cols>" + "".join(out) + "</cols>"
x = re.sub(r"<cols>(.*?)</cols>", fix_cols, x, flags=re.S)
x = re.sub(r'<dimension ref="([A-Z0-9:]+)"/>', lambda m: '<dimension ref="' + REF.sub(shref, m.group(1)) + '"/>', x)
x = re.sub(r'(<pageSetup [^>]*?)scale="\d+"', rf'\g<1>scale="{SCALE}"', x)
files["xl/worksheets/sheet1.xml"] = x.encode()

wb = files["xl/workbook.xml"].decode()
wb = re.sub(r"(_xlnm\.Print_Area[^>]*>)([^<]+)", lambda m: m.group(1) + REF.sub(lambda r: "$" + sh(r.group(1)) + "$" + r.group(2), m.group(2)), wb)
files["xl/workbook.xml"] = wb.encode()

dr = files["xl/drawings/drawing1.xml"].decode()   # hình vẽ neo theo cột (đếm từ 0)
dr = re.sub(r"<xdr:col>(\d+)</xdr:col>", lambda m: f"<xdr:col>{int(m.group(1)) + N if int(m.group(1)) >= AT - 1 else m.group(1)}</xdr:col>", dr)
files["xl/drawings/drawing1.xml"] = dr.encode()

with zipfile.ZipFile(DST, "w", zipfile.ZIP_DEFLATED) as z:
    for i in zin.infolist(): z.writestr(i, files[i.filename])
print("Đã lưu", DST)
