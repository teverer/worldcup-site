"""Generate docs/delivery/用户手册.tex from the Markdown manual."""

from __future__ import annotations

from pathlib import Path
import re


ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs" / "delivery"
SOURCE = DOCS / "用户手册.md"
OUTPUT = DOCS / "用户手册.tex"

IMAGE_RE = re.compile(r"!\[([^\]]*)\]\(([^)]+)\)")
SECTION_RE = re.compile(r"^[一二三四五六七八九十]+、\s*")
NUMBERED_HEADING_RE = re.compile(r"^\d+(?:\.\d+)*\s+")
NUMBERED_ITEM_RE = re.compile(r"^\d+\.\s+(.*)$")


PREAMBLE = r"""\documentclass[UTF8,a4paper,zihao=-4]{ctexart}

\usepackage[margin=2.5cm,headheight=15pt]{geometry}
\usepackage{array}
\usepackage{booktabs}
\usepackage{enumitem}
\usepackage{fancyhdr}
\usepackage{float}
\usepackage{graphicx}
\usepackage{hyperref}
\usepackage{longtable}
\usepackage{listings}
\usepackage{needspace}
\usepackage{xcolor}

\definecolor{manualGreen}{HTML}{164A36}
\definecolor{codeBackground}{HTML}{F6F8FA}
\definecolor{codeText}{HTML}{1F2937}
\definecolor{codeKeyword}{HTML}{1D4ED8}
\definecolor{codeString}{HTML}{B42318}
\definecolor{codeComment}{HTML}{6B7280}
\definecolor{codeBorder}{HTML}{CBD5E1}

\hypersetup{
    colorlinks=true,
    linkcolor=manualGreen,
    urlcolor=manualGreen,
    citecolor=manualGreen,
    pdftitle={世界杯40年概展用户手册},
    pdfauthor={国足世界杯夺冠队}
}

\setlength{\parindent}{2em}
\setlength{\parskip}{0.35em}
\linespread{1.3}
\setlist[itemize]{nosep,leftmargin=2.2em}
\setlist[enumerate]{nosep,leftmargin=2.4em}
\renewcommand{\arraystretch}{1.3}
\sloppy

\pagestyle{fancy}
\fancyhf{}
\fancyhead[L]{世界杯40年概展}
\fancyhead[R]{用户手册}
\fancyfoot[C]{\thepage}
\renewcommand{\headrulewidth}{0.4pt}

\lstset{
    backgroundcolor=\color{codeBackground},
    basicstyle=\color{codeText}\ttfamily\footnotesize,
    keywordstyle=\color{codeKeyword}\bfseries,
    stringstyle=\color{codeString},
    commentstyle=\color{codeComment}\itshape,
    breaklines=true,
    breakatwhitespace=false,
    columns=fullflexible,
    float=H,
    frame=single,
    framerule=0.4pt,
    rulecolor=\color{codeBorder},
    keepspaces=true,
    showstringspaces=false,
    tabsize=4,
    xleftmargin=0.8em,
    xrightmargin=0.8em,
    aboveskip=0.8em,
    belowskip=0.8em
}

\newcommand{\code}[1]{\texttt{\detokenize{#1}}}
\newcommand{\manualimage}[2]{%
    \Needspace{0.40\textheight}%
    \begin{figure}[H]
        \centering
        \includegraphics[width=\linewidth,height=0.52\textheight,keepaspectratio]{#1}
        \par\smallskip
        {\small #2}
    \end{figure}
}

\title{\textbf{世界杯40年概展\\[0.5em]用户手册}}
\author{国足世界杯夺冠队\\文档整理：石子川 2411966}
\date{2026年11月28日}

\begin{document}

\maketitle

\begin{center}
\begin{tabular}{ll}
\toprule
团队 & 国足世界杯夺冠队 \\
文档整理 & 石子川 2411966 \\
更新日期 & 2026年11月28日 \\
封面说明 & 本手册使用的截图保存在 \code{images/user-manual/} \\
\bottomrule
\end{tabular}
\end{center}

\vspace{1em}

\noindent
本手册面向首次使用“世界杯40年概展”的普通访客、登录用户和管理员，按“启动网站、浏览公开数据、注册登录、参与留言、使用后台”的顺序说明主要操作。

\tableofcontents
\newpage

"""


def latex_escape(value: str) -> str:
    replacements = {
        "\\": r"\textbackslash{}",
        "&": r"\&",
        "%": r"\%",
        "$": r"\$",
        "#": r"\#",
        "_": r"\_",
        "{": r"\{",
        "}": r"\}",
        "~": r"\textasciitilde{}",
        "^": r"\textasciicircum{}",
    }
    return "".join(replacements.get(char, char) for char in value)


def inline(value: str) -> str:
    parts = re.split(r"(`[^`]*`)", value)
    result: list[str] = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) >= 2:
            result.append(r"\code{" + part[1:-1] + "}")
            continue
        escaped = latex_escape(part)
        escaped = re.sub(
            r"\*\*(.+?)\*\*",
            lambda match: r"\textbf{" + latex_escape(match.group(1)) + "}",
            escaped,
        )
        result.append(escaped)
    return "".join(result)


def heading_title(value: str, numbered: bool) -> str:
    value = value.strip()
    if numbered:
        value = NUMBERED_HEADING_RE.sub("", value)
    else:
        value = SECTION_RE.sub("", value)
    return inline(value)


def emit_table(rows: list[list[str]]) -> str:
    if len(rows) < 2:
        return ""
    headers = rows[0]
    body = [
        row
        for row in rows[1:]
        if not all(cell.replace(":", "").strip() and set(cell.replace(":", "").strip()) <= {"-"} for cell in row)
    ]
    columns = len(headers)
    widths = {
        2: [0.28, 0.62],
        3: [0.24, 0.24, 0.42],
        4: [0.18, 0.20, 0.20, 0.32],
    }.get(columns, [0.86 / columns] * columns)
    spec = "".join(r">{\raggedright\arraybackslash}p{" + f"{width:.3f}" + r"\linewidth}" for width in widths)
    output = [
        r"\begingroup",
        r"\small",
        rf"\begin{{longtable}}{{{spec}}}",
        r"\toprule",
        " & ".join(inline(cell) for cell in headers) + r" \\",
        r"\midrule",
    ]
    for row in body:
        values = row[:columns]
        values += [""] * (columns - len(values))
        output.append(" & ".join(inline(cell) for cell in values) + r" \\")
    output.extend([r"\bottomrule", r"\end{longtable}", r"\endgroup", ""])
    return "\n".join(output)


def build() -> None:
    lines = SOURCE.read_text(encoding="utf-8").splitlines()
    output = [PREAMBLE]
    paragraph: list[str] = []
    index = 0
    started = False

    def flush_paragraph() -> None:
        if paragraph:
            output.append(inline(" ".join(part.strip() for part in paragraph)))
            output.append("")
            paragraph.clear()

    while index < len(lines):
        raw = lines[index].rstrip()
        stripped = raw.strip()

        if not started:
            if raw.startswith("## "):
                started = True
            else:
                index += 1
                continue

        if stripped.startswith("```"):
            flush_paragraph()
            language = stripped[3:].strip().lower()
            index += 1
            code_lines: list[str] = []
            while index < len(lines) and not lines[index].strip().startswith("```"):
                code_lines.append(lines[index].rstrip())
                index += 1
            options = "[language=PHP]" if language == "php" else ""
            output.extend(
                [
                    r"\Needspace{0.20\textheight}",
                    rf"\begin{{lstlisting}}{options}",
                    *code_lines,
                    r"\end{lstlisting}",
                    "",
                ]
            )
            index += 1
            continue

        if stripped.startswith("|") and stripped.endswith("|"):
            flush_paragraph()
            rows: list[list[str]] = []
            while index < len(lines):
                candidate = lines[index].strip()
                if not (candidate.startswith("|") and candidate.endswith("|")):
                    break
                rows.append([cell.strip() for cell in candidate.strip("|").split("|")])
                index += 1
            output.append(emit_table(rows))
            continue

        image = IMAGE_RE.fullmatch(stripped)
        if image:
            flush_paragraph()
            path = image.group(2)
            caption = image.group(1)
            caption_index = index + 1
            while caption_index < len(lines) and not lines[caption_index].strip():
                caption_index += 1
            if caption_index < len(lines) and lines[caption_index].strip().startswith("图 "):
                caption = lines[caption_index].strip()
                index = caption_index
            output.append(rf"\manualimage{{{path}}}{{{inline(caption)}}}")
            output.append("")
            index += 1
            continue

        if raw.startswith("## "):
            flush_paragraph()
            output.extend([r"\section{" + heading_title(raw[3:], numbered=False) + "}", ""])
            index += 1
            continue

        if raw.startswith("### "):
            flush_paragraph()
            output.extend([r"\subsection{" + heading_title(raw[4:], numbered=True) + "}", ""])
            index += 1
            continue

        if stripped.startswith("- "):
            flush_paragraph()
            items: list[str] = []
            while index < len(lines) and lines[index].strip().startswith("- "):
                items.append(lines[index].strip()[2:])
                index += 1
            output.append(r"\begin{itemize}")
            output.extend(r"\item " + inline(item) for item in items)
            output.extend([r"\end{itemize}", ""])
            continue

        numbered_item = NUMBERED_ITEM_RE.match(stripped)
        if numbered_item:
            flush_paragraph()
            items = []
            while index < len(lines):
                match = NUMBERED_ITEM_RE.match(lines[index].strip())
                if not match:
                    break
                items.append(match.group(1))
                index += 1
            output.append(r"\begin{enumerate}")
            output.extend(r"\item " + inline(item) for item in items)
            output.extend([r"\end{enumerate}", ""])
            continue

        if stripped.startswith("> "):
            flush_paragraph()
            quote_lines: list[str] = []
            while index < len(lines) and lines[index].strip().startswith("> "):
                quote_lines.append(lines[index].strip()[2:])
                index += 1
            output.append(r"\begin{quote}")
            output.append(inline(" ".join(quote_lines)))
            output.extend([r"\end{quote}", ""])
            continue

        if raw.startswith("图 "):
            flush_paragraph()
            output.extend([r"\begin{center}", inline(stripped), r"\end{center}", ""])
            index += 1
            continue

        if not stripped:
            flush_paragraph()
        else:
            paragraph.append(stripped)
        index += 1

    flush_paragraph()
    output.extend([r"\end{document}", ""])
    OUTPUT.write_text("\n".join(output), encoding="utf-8")
    print(OUTPUT)


if __name__ == "__main__":
    build()
