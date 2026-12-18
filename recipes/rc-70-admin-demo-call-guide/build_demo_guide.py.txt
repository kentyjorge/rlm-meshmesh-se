"""Builds a Revenue Cloud demo call guide (Word) from a JSON spec.

Usage:  python3 build_demo_guide.py spec.json out.docx

Spec keys: title, subtitle, meta, intro, footer, custom_label, blocks[].
Block types:
  heading  {text, level}            para    {text, italic?, bold?, size?, muted?}
  label    {text}                   bullets {items[]}        steps {items[]} (numbered 1..n)
  table    {headers[], rows[][], widths?[] inches, total 6.9}
  callout  {style: info|note|custom, title, lines[]}
  topic    {num, title, minutes, talk[], click[], tech{headers[], rows[][]}, custom[]?}
  pagebreak
Inline markup in any text: **bold**, `code`.
"""
import json
import sys
from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Pt, RGBColor, Inches, Cm

NAVY = RGBColor(0x03, 0x2D, 0x60)
BLUE = RGBColor(0x01, 0x76, 0xD3)
GREY = RGBColor(0x5C, 0x5C, 0x5C)

doc = Document()
sec = doc.sections[0]
sec.left_margin = sec.right_margin = Inches(0.8)
sec.top_margin = sec.bottom_margin = Inches(0.7)

st = doc.styles["Normal"]
st.font.name = "Calibri"
st.font.size = Pt(10.5)
for name, size, color in (("Heading 1", 16, NAVY), ("Heading 2", 13, BLUE), ("Heading 3", 11, NAVY)):
    s = doc.styles[name]
    s.font.name = "Calibri"
    s.font.size = Pt(size)
    s.font.color.rgb = color
    s.font.bold = True


def shade(cell, hex_fill):
    tcPr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), hex_fill)
    tcPr.append(shd)


def para(text="", bold=False, italic=False, size=None, color=None, space_after=4):
    p = doc.add_paragraph()
    add_runs(p, text, bold=bold, italic=italic, size=size, color=color)
    p.paragraph_format.space_after = Pt(space_after)
    return p


def add_runs(p, text, bold=False, italic=False, size=None, color=None):
    """Supports **bold** and `code` inline markers."""
    import re
    for part in re.split(r"(\*\*[^*]+\*\*|`[^`]+`)", text):
        if not part:
            continue
        r = p.add_run()
        if part.startswith("**"):
            r.text = part[2:-2]
            r.bold = True
        elif part.startswith("`"):
            r.text = part[1:-1]
            r.font.name = "Consolas"
            r.font.size = Pt(9.5)
            r.font.color.rgb = NAVY
        else:
            r.text = part
            r.bold = bold
        r.italic = italic
        if size:
            r.font.size = Pt(size)
        if color and not part.startswith("`"):
            r.font.color.rgb = color


def bullets(items, style="List Bullet"):
    for n, it in enumerate(items, 1):
        if style == "List Number":
            p = doc.add_paragraph()
            p.paragraph_format.left_indent = Inches(0.25)
            p.paragraph_format.first_line_indent = Inches(-0.2)
            add_runs(p, f"{n}.  " + it)
        else:
            p = doc.add_paragraph(style=style)
            add_runs(p, it)
        p.paragraph_format.space_after = Pt(2)


def label(text):
    p = para(text, bold=True, color=BLUE, space_after=2)
    p.paragraph_format.space_before = Pt(6)


def table(headers, rows, widths=None):
    t = doc.add_table(rows=1, cols=len(headers))
    t.style = "Table Grid"
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    for i, h in enumerate(headers):
        c = t.rows[0].cells[i]
        c.text = ""
        add_runs(c.paragraphs[0], h, bold=True, color=RGBColor(0xFF, 0xFF, 0xFF), size=9.5)
        shade(c, "032D60")
    for row in rows:
        cells = t.add_row().cells
        for i, v in enumerate(row):
            cells[i].text = ""
            add_runs(cells[i].paragraphs[0], str(v), size=9.5)
    total = 6.9
    if not widths:
        n = len(headers)
        widths = {2: [2.2, 4.7], 3: [1.7, 2.6, 2.6], 4: [1.6, 1.6, 1.9, 1.8]}.get(n, [total / n] * n)
    t.autofit = False
    grid = t._tbl.tblGrid
    for i, gc in enumerate(grid.findall(qn("w:gridCol"))):
        gc.set(qn("w:w"), str(int(widths[i] * 1440)))
    for row in t.rows:
        for i, w in enumerate(widths):
            row.cells[i].width = Inches(w)
    doc.add_paragraph().paragraph_format.space_after = Pt(2)
    return t


def callout(title, lines, fill="EAF4FD", title_color=NAVY):
    t = doc.add_table(rows=1, cols=1)
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    c = t.rows[0].cells[0]
    shade(c, fill)
    c.text = ""
    add_runs(c.paragraphs[0], title, bold=True, color=title_color)
    for ln in lines:
        p = c.add_paragraph()
        add_runs(p, ("• " + ln) if not ln.startswith("  ") else ln.strip(), size=9.5)
        p.paragraph_format.space_after = Pt(1)
    doc.add_paragraph().paragraph_format.space_after = Pt(2)


def custom_box(lines, title="Custom build"):
    callout(title, lines, fill="FFF4E5", title_color=RGBColor(0xA9, 0x61, 0x00))


def section(num, title, minutes, talk, click, tech_headers, tech_rows, custom=None, extra=None):
    doc.add_heading(f"{num}. {title}", level=1)
    para(f"Suggested time: {minutes} min", italic=True, color=GREY, size=9.5)
    label("Talk track")
    bullets(talk)
    label("Click path")
    bullets(click, style="List Number")
    label("Under the hood")
    table(tech_headers, tech_rows)
    if extra:
        extra()
    if custom:
        custom_box(custom, CUSTOM_LABEL)


# ---------------------------------------------------------------- footer with page numbers
def add_page_number(section_):
    p = section_.footer.paragraphs[0]
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    r = p.add_run(FOOTER + "  ·  Page ")
    r.font.size = Pt(8)
    r.font.color.rgb = GREY
    run = p.add_run()
    for tag, text in (("begin", None), (None, "PAGE"), ("end", None)):
        if tag:
            el = OxmlElement("w:fldChar")
            el.set(qn("w:fldCharType"), tag)
        else:
            el = OxmlElement("w:instrText")
            el.set(qn("xml:space"), "preserve")
            el.text = text
        run._r.append(el)
    run.font.size = Pt(8)



spec = json.load(open(sys.argv[1]))
FOOTER = spec.get("footer", spec.get("title", "Demo Guide"))
CUSTOM_LABEL = spec.get("custom_label", "Custom build")
add_page_number(sec)

para(spec["title"], bold=True, size=26, color=NAVY, space_after=2)
para(spec.get("subtitle", ""), size=12, color=BLUE, space_after=10)
if spec.get("meta"):
    para(spec["meta"], color=GREY, size=9.5)
if spec.get("intro"):
    para(spec["intro"], space_after=8)

STYLES = {"info": "EAF4FD", "note": "F3F3F3"}
for b in spec["blocks"]:
    t = b["type"]
    if t == "heading":
        doc.add_heading(b["text"], level=b.get("level", 1))
    elif t == "para":
        para(b["text"], bold=b.get("bold", False), italic=b.get("italic", False), size=b.get("size"),
             color=GREY if (b.get("muted") or b.get("italic")) else None)
    elif t == "label":
        label(b["text"])
    elif t == "bullets":
        bullets(b["items"])
    elif t == "steps":
        bullets(b["items"], style="List Number")
    elif t == "table":
        table(b["headers"], b["rows"], b.get("widths"))
    elif t == "callout":
        if b.get("style") == "custom":
            custom_box(b["lines"], b.get("title", CUSTOM_LABEL))
        else:
            callout(b.get("title", ""), b["lines"], fill=STYLES.get(b.get("style", "info"), "EAF4FD"))
    elif t == "topic":
        section(b["num"], b["title"], b["minutes"], b["talk"], b["click"],
                b["tech"]["headers"], b["tech"]["rows"], custom=b.get("custom"))
    elif t == "pagebreak":
        doc.add_page_break()
    else:
        raise SystemExit("Unknown block type: " + t)

doc.save(sys.argv[2])
print("saved", sys.argv[2])
