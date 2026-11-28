"""Chuẩn bị 3 mẫu Word thủ tục vào cổng LP1PP: chỉ thay chữ trong các ô cần điền bằng {{placeholder}},
giữ nguyên định dạng, bảng, logo. Chạy lại khi có mẫu mới:
    python3 scripts/prepare-gate-templates.py <material.docx> <visitor.docx> <induction.docx>
Kết quả ghi vào templates/word/ (file gốc không bị sửa)."""
import copy
import sys
from pathlib import Path

from docx import Document
from docx.oxml.ns import qn

OUT = Path(__file__).resolve().parent.parent / "templates" / "word"


def set_runs(par, text):
    """Giữ run đầu (định dạng gốc), xoá các run sau, đặt chữ mới. Đoạn rỗng thì tạo run theo định dạng dấu đoạn."""
    runs = par.runs
    if runs:
        runs[0].text = text
        for r in runs[1:]:
            r._r.getparent().remove(r._r)
        return
    r = par.add_run(text)
    mark = par._p.find(qn("w:pPr") + "/" + qn("w:rPr"))
    if mark is not None:
        r._r.insert(0, copy.deepcopy(mark))


def set_cell(cell, text, like=None):
    """like: ô mẫu để chép định dạng chữ khi ô cần điền đang trống"""
    pars = cell.paragraphs
    set_runs(pars[0], text)
    if like is not None and like.paragraphs[0].runs:
        r = pars[0].runs[0]._r
        old = r.find(qn("w:rPr"))
        if old is not None:
            r.remove(old)
        src = like.paragraphs[0].runs[0]._r.find(qn("w:rPr"))
        if src is not None:
            r.insert(0, copy.deepcopy(src))
        # dấu đoạn cũng lấy cỡ chữ của ô mẫu, nếu không dòng sẽ cao hơn và tràn trang
        ppr, src_ppr = pars[0]._p.find(qn("w:pPr")), like.paragraphs[0]._p.find(qn("w:pPr"))
        if ppr is not None and src_ppr is not None and src_ppr.find(qn("w:rPr")) is not None:
            if ppr.find(qn("w:rPr")) is not None:
                ppr.remove(ppr.find(qn("w:rPr")))
            ppr.append(copy.deepcopy(src_ppr.find(qn("w:rPr"))))
    for p in pars[1:]:
        p._p.getparent().remove(p._p)


def set_last_run(par, text):
    par.runs[-1].text = text


def material(src):
    d = Document(src)
    p = d.paragraphs[6]
    p.runs[4].text = "{{pass_no}}"
    p.runs[10].text = "{{request_date}}"
    t = d.tables[0]
    c = lambda r, i: t.rows[r].cells[i]
    set_last_run(c(1, 0).paragraphs[0], "   {{contractor}}")
    set_last_run(c(1, 9).paragraphs[0], "Means of transportation): {{transport}}")
    for (r, i, k) in [(2, 2, "package"), (3, 2, "requester"), (4, 2, "position"), (5, 2, "phone"),
                      (2, 14, "driver"), (3, 14, "driver_id"), (4, 14, "plate")]:
        set_cell(c(r, i), "{{%s}}" % k)
    set_last_run(c(7, 0).paragraphs[0], "Từ ngày/From  {{from}}  đến ngày/to: {{to}}")
    set_last_run(c(7, 14).paragraphs[0], ": {{gate}}")
    # dòng 1 của bảng vật tư làm dòng mẫu, xoá các dòng ví dụ còn lại
    for (i, k) in [(0, "no"), (1, "name"), (3, "register"), (6, "type"), (8, "unit"), (9, "qty"), (15, "remark")]:
        set_cell(c(9, i), "{{m.%s}}" % k)
    for r in [12, 11, 10]:
        tr = t.rows[r]._tr
        tr.getparent().remove(tr)
    d.save(OUT / "giay-phep-mang-vttb.docx")


def visitor(src):
    d = Document(src)
    t = d.tables[1]
    c = lambda r, i: t.rows[r].cells[i]
    for (r, i, k) in [(2, 9, "v_requester"), (2, 22, "v_position"), (3, 9, "v_company"), (3, 22, "v_phone"),
                      (21, 10, "from"), (21, 18, "to")]:
        set_cell(c(r, i), "{{%s}}" % k)
    set_runs(c(8, 0).paragraphs[0], "Purpose of Entering/ Mục đích vào công trường: {{v_purpose}}")
    set_runs(c(8, 14).paragraphs[0], "Date/Ngày & Time/Thời gian: {{time}}")
    set_runs(c(8, 20).paragraphs[0], "Gate No./Cổng số: {{gate}}")
    for (i, k) in [(0, "no"), (1, "name"), (8, "company"), (12, "id"), (15, "address"), (23, "remark")]:
        set_cell(c(10, i), "{{p.%s}}" % k)
    for r in range(20, 10, -1):
        tr = t.rows[r]._tr
        tr.getparent().remove(tr)
    # trang CCCD: tiêu đề lặp theo từng người, bỏ ảnh mẫu để dán ảnh CCCD thật
    body = d.element.body
    pars = [el for el in body if el.tag == qn("w:p")]
    title = next(p for p in d.paragraphs if p.text.startswith("CĂN CƯỚC"))
    set_last_run(title, " – {{c.title}}")
    for el in pars:
        if el.xpath(".//w:drawing"):
            body.remove(el)
    d.save(OUT / "visitor-request.docx")


def induction(src):
    d = Document(src)
    t = d.tables[0]
    c = lambda r, i: t.rows[r].cells[i]
    for (r, i, k) in [(0, 1, "no"), (1, 1, "name"), (2, 1, "address"), (4, 1, "contractor"), (4, 3, "phone"),
                      (5, 3, "date")]:
        set_cell(c(r, i), "{{i.%s}}" % k)
    set_cell(c(5, 1), "{{i.company}}", like=c(4, 1))
    d.save(OUT / "visitor-safety-induction.docx")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    material(sys.argv[1])
    visitor(sys.argv[2])
    induction(sys.argv[3])
    print("Đã ghi mẫu vào", OUT)
