"""Build docs/delivery/用户手册.docx from the Markdown source and screenshots."""

from pathlib import Path
import re

from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor


ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs" / "delivery"
SOURCE = DOCS / "用户手册.md"
OUTPUT = DOCS / "用户手册.docx"
IMAGE_RE = re.compile(r"!\[([^\]]*)\]\(([^)]+)\)")
LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")


def shade(paragraph, fill):
    properties = paragraph._p.get_or_add_pPr()
    shading = OxmlElement("w:shd")
    shading.set(qn("w:fill"), fill)
    properties.append(shading)


def set_chinese_font(run, name="Microsoft YaHei", size=None, bold=None, color=None):
    run.font.name = name
    run._element.rPr.rFonts.set(qn("w:eastAsia"), name)
    if size is not None:
        run.font.size = Pt(size)
    if bold is not None:
        run.bold = bold
    if color is not None:
        run.font.color.rgb = RGBColor(*color)


def clean_inline(text):
    text = LINK_RE.sub(lambda match: match.group(1), text)
    text = text.replace("`", "")
    text = text.replace("**", "")
    return text.strip()


def add_image(doc, path):
    image_path = (DOCS / path).resolve()
    if not image_path.is_file():
        raise FileNotFoundError(image_path)
    paragraph = doc.add_paragraph()
    paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
    paragraph.add_run().add_picture(str(image_path), width=Inches(6.65))


def add_markdown_table(doc, rows):
    if len(rows) < 2:
        return
    headers = rows[0]
    data_rows = [
        row for row in rows[1:]
        if not all(set(cell.replace(":", "").strip()) <= {"-"} and cell.strip() for cell in row)
    ]
    table = doc.add_table(rows=1, cols=len(headers))
    table.style = "Light Grid Accent 1"
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    for index, value in enumerate(headers):
        cell = table.rows[0].cells[index]
        cell.text = clean_inline(value)
        for run in cell.paragraphs[0].runs:
            set_chinese_font(run, size=9, bold=True)
    for row_values in data_rows:
        cells = table.add_row().cells
        for index, value in enumerate(row_values[: len(headers)]):
            cells[index].text = clean_inline(value)
            for run in cells[index].paragraphs[0].runs:
                set_chinese_font(run, size=9)
    doc.add_paragraph()


def build():
    document = Document()
    section = document.sections[0]
    section.top_margin = Inches(0.7)
    section.bottom_margin = Inches(0.7)
    section.left_margin = Inches(0.75)
    section.right_margin = Inches(0.75)

    styles = document.styles
    styles["Normal"].font.name = "Microsoft YaHei"
    styles["Normal"]._element.rPr.rFonts.set(qn("w:eastAsia"), "Microsoft YaHei")
    styles["Normal"].font.size = Pt(10.5)
    styles["Normal"].paragraph_format.line_spacing = 1.35
    for style_name in ("Title", "Heading 1", "Heading 2"):
        style = styles[style_name]
        style.font.name = "Microsoft YaHei"
        style._element.rPr.rFonts.set(qn("w:eastAsia"), "Microsoft YaHei")
        style.font.color.rgb = RGBColor(22, 74, 54)

    footer = section.footer.paragraphs[0]
    footer.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = footer.add_run("世界杯40年概展 · 用户手册")
    set_chinese_font(run, size=8, color=(105, 120, 111))

    lines = SOURCE.read_text(encoding="utf-8").splitlines()
    in_code = False
    code_lines = []
    table_rows = []

    def flush_code():
        nonlocal code_lines
        if not code_lines:
            return
        paragraph = document.add_paragraph()
        shade(paragraph, "F0F3F1")
        paragraph.paragraph_format.left_indent = Inches(0.2)
        paragraph.paragraph_format.space_after = Pt(6)
        run = paragraph.add_run("\n".join(code_lines))
        set_chinese_font(run, name="Consolas", size=8.5)
        code_lines = []

    def flush_table():
        nonlocal table_rows
        if table_rows:
            add_markdown_table(document, table_rows)
            table_rows = []

    for raw_line in lines:
        line = raw_line.rstrip()
        if line.startswith("```"):
            if in_code:
                flush_code()
                in_code = False
            else:
                flush_table()
                in_code = True
            continue
        if in_code:
            code_lines.append(line)
            continue

        if line.strip().startswith("|") and line.strip().endswith("|"):
            values = [value.strip() for value in line.strip().strip("|").split("|")]
            table_rows.append(values)
            continue
        flush_table()

        if not line.strip():
            continue

        image = IMAGE_RE.fullmatch(line.strip())
        if image:
            add_image(document, image.group(2))
            continue

        if line.startswith("# "):
            paragraph = document.add_heading(clean_inline(line[2:]), level=0)
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            continue
        if line.startswith("## "):
            paragraph = document.add_heading(clean_inline(line[3:]), level=1)
            continue
        if line.startswith("### "):
            document.add_heading(clean_inline(line[4:]), level=2)
            continue
        if line.startswith("> "):
            paragraph = document.add_paragraph()
            paragraph.paragraph_format.left_indent = Inches(0.3)
            run = paragraph.add_run(clean_inline(line[2:]))
            set_chinese_font(run, size=9, color=(85, 105, 94))
            continue
        if line.startswith("- "):
            paragraph = document.add_paragraph(style="List Bullet")
            run = paragraph.add_run(clean_inline(line[2:]))
            set_chinese_font(run)
            continue
        numbered = re.match(r"^(\d+)\.\s+(.*)$", line)
        if numbered:
            paragraph = document.add_paragraph(style="List Number")
            run = paragraph.add_run(clean_inline(numbered.group(2)))
            set_chinese_font(run)
            continue
        if line.startswith("图 "):
            paragraph = document.add_paragraph()
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            run = paragraph.add_run(clean_inline(line))
            set_chinese_font(run, size=9, color=(95, 110, 101))
            continue

        paragraph = document.add_paragraph()
        run = paragraph.add_run(clean_inline(line))
        set_chinese_font(run)

    flush_code()
    flush_table()
    document.save(OUTPUT)
    print(OUTPUT)


if __name__ == "__main__":
    build()
