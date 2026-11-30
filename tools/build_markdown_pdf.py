"""把 docs/delivery 下的 Markdown 渲染为中文 A4 PDF。

用法：
    python tools/build_markdown_pdf.py docs/delivery/需求文档.md 输出.pdf

依赖：Python 的 markdown 包；本机安装的 Edge 或 Chrome（无头打印）。
"""

from __future__ import annotations

from html import escape
import subprocess
import sys
import tempfile
from pathlib import Path

import markdown

CSS = """
@page { size: A4; margin: 18mm 16mm; }
body {
  font-family: "Microsoft YaHei", "SimSun", sans-serif;
  font-size: 11pt; line-height: 1.75; color: #222;
}
h1 { font-size: 20pt; text-align: center; margin: 0 0 8mm; }
h2 {
  font-size: 15pt; margin: 8mm 0 3mm; padding-bottom: 2mm;
  border-bottom: 2px solid #1b5e20; page-break-after: avoid;
}
h3 { font-size: 13pt; margin: 6mm 0 2mm; page-break-after: avoid; }
p { margin: 0 0 3mm; }
table { width: 100%; border-collapse: collapse; margin: 4mm 0; font-size: 9.5pt; }
th, td { border: 1px solid #999; padding: 2mm 2.5mm; vertical-align: top; }
th { background: #eef4ee; }
tr { page-break-inside: avoid; }
code {
  font-family: Consolas, "Courier New", monospace;
  background: #f3f3f3; padding: 0 1mm;
}
pre {
  background: #f6f6f6; border: 1px solid #ddd; padding: 3mm;
  white-space: pre-wrap; word-break: break-all; page-break-inside: avoid;
}
blockquote {
  margin: 0 0 3mm; padding-left: 3mm; color: #555;
  border-left: 3px solid #9e9e9e;
}
ul, ol { padding-left: 6mm; margin: 0 0 3mm; }
hr { border: none; border-top: 1px solid #ccc; margin: 5mm 0; }
img { display: block; max-width: 100%; height: auto; margin: 2mm auto 0; }
.page-break { display: none; }
.page-break + h2 { break-before: page; }
.caption { text-align: center; color: #50645d; font-size: 9pt; margin: 0 0 4mm; }
.edition { color: #275b4b; font-size: 10pt; font-weight: bold; margin: 0 0 3mm; }

@page design {
  size: A4;
  margin: 16mm 17mm 18mm;
  @bottom-left { content: "世界杯40年概展  /  设计文档"; color: #50645d; font-size: 8pt; }
  @bottom-right { content: counter(page) " / " counter(pages); color: #50645d; font: 8pt Consolas; }
}
body:has(.edition) {
  page: design;
  font-size: 10.5pt;
  line-height: 1.58;
  color: #1d2925;
  print-color-adjust: exact;
}
body:has(.edition) h1 { text-align: left; font-size: 22pt; margin: 0 0 4mm; }
body:has(.edition) h2 { color: #193d32; margin: 6mm 0 3mm; border-color: #397960; }
body:has(.edition) h2:first-child, .page-break + h2 { margin-top: 0; }
body:has(.edition) h3 { font-size: 12pt; margin: 5mm 0 2mm; }
body:has(.edition) table { font-size: 9pt; margin: 2mm 0 3mm; }
body:has(.edition) th, body:has(.edition) td {
  border-color: #d0dcd6;
  padding: 1.15mm 1.7mm;
  line-height: 1.35;
}
body:has(.edition) th { background: #e7f1ec; color: #193d32; text-align: left; }
body:has(.edition) tbody tr:nth-child(even) { background: #f5f8f6; }
body:has(.edition) table:has(th:nth-child(5)) { table-layout: fixed; }
body:has(.edition) table:has(th:nth-child(5)) th:nth-child(1) { width: 21%; }
body:has(.edition) table:has(th:nth-child(5)) th:nth-child(2) { width: 17%; }
body:has(.edition) table:has(th:nth-child(5)) th:nth-child(3) { width: 6%; }
body:has(.edition) table:has(th:nth-child(5)) th:nth-child(4) { width: 19%; }
body:has(.edition) table:has(th:nth-child(5)) td {
  padding: 0.83mm 1.6mm;
  line-height: 1.25;
}
.flow-start ~ h3:has(+ p img) { margin-top: 3mm; }
img[src*="-read.svg"], img[src*="-edit.svg"], img[src*="-comment.svg"], img[src*="-download.svg"] {
  max-height: 25mm;
  margin-top: 0;
}
p:has(> img) { margin-bottom: 0; }
body:has(.edition) code { background: transparent; padding: 0; word-break: break-word; }
body:has(.edition) li { margin: 0 0 2mm; }
"""

BROWSERS = [
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
]


def find_browser() -> str:
    for path in BROWSERS:
        if Path(path).is_file():
            return path
    raise SystemExit("Edge/Chrome was not found.")


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip())
        return 2

    source = Path(sys.argv[1]).resolve()
    output = Path(sys.argv[2]).resolve()
    if not source.is_file():
        raise SystemExit(f"Source not found: {source}")

    text = source.read_text(encoding="utf-8-sig")
    body = markdown.markdown(
        text,
        extensions=["tables", "fenced_code", "sane_lists"],
    )
    base_url = escape(source.parent.as_uri() + "/", quote=True)
    html = (
        "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">"
        f'<base href="{base_url}"><title>{escape(source.stem)}</title><style>{CSS}</style></head>'
        f"<body>{body}</body></html>"
    )

    build_dir = source.parent / "build"
    build_dir.mkdir(exist_ok=True)
    html_path = build_dir / f"{source.stem}.html"
    html_path.write_text(html, encoding="utf-8")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="wc-pdf-", ignore_cleanup_errors=True) as profile:
        command = [
            find_browser(),
            "--headless",
            "--disable-gpu",
            "--disable-extensions",
            "--no-first-run",
            "--no-default-browser-check",
            f"--user-data-dir={profile}",
            "--no-pdf-header-footer",
            "--virtual-time-budget=5000",
            f"--print-to-pdf={output}",
            html_path.as_uri(),
        ]
        result = subprocess.run(
            command,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    if result.returncode != 0 or not output.is_file():
        print(result.stdout)
        print(result.stderr)
        raise SystemExit("PDF generation failed.")

    print(f"PDF written: {output} ({output.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
