#!/usr/bin/env python3
"""Publish the bilingual Vim help with stable help-tag anchors."""

import argparse
import html
from pathlib import Path
import re
import shutil
from urllib.parse import quote, unquote, urlsplit


ROOT = Path(__file__).resolve().parents[2]
SITE = "https://dirichy.github.io/vimoi.nvim/"
DOCUMENTS = {"en": "doc/vimoi.txt", "zh": "doc/vimoi.cnx"}
EXTERNAL_TAGS = {"vim.ui.select()": "https://neovim.io/doc/user/lua/#vim.ui.select()"}
TOKEN = re.compile(r"\*([^\s*]+)\*|\|([^\s|]+)\||`([^`\n]+)`|(https?://[^\s<>]+)")


def render_help(source):
    """Keep help layout; interpret tags and links only outside example blocks."""
    tags = set()
    references = set()

    def token_html(match):
        tag, reference, code, url = match.groups()
        if tag:
            if tag in tags:
                raise ValueError(f"duplicate help tag: {tag}")
            tags.add(tag)
            return (f'<a class="tag" id="{html.escape(tag, quote=True)}" '
                    f'href="#{quote(tag, safe="")}">{html.escape(tag)}</a>')
        if reference:
            references.add(reference)
            href = EXTERNAL_TAGS.get(reference, "#" + quote(reference, safe=""))
            return f'<a href="{html.escape(href, quote=True)}">{html.escape(reference)}</a>'
        if code:
            return f"<code>{html.escape(code)}</code>"
        return f'<a href="{html.escape(url, quote=True)}">{html.escape(url)}</a>'

    output = []
    in_example = False
    for line in source.splitlines():
        if in_example:
            if line.startswith("<"):
                output.append("</code>")
                in_example = False
                line = line[1:]
            elif line and not line[0].isspace():
                output.append("</code>")
                in_example = False
            else:
                output.append(html.escape(line) + "\n")
                continue
        example = re.search(r"(?:^|\s)>([a-zA-Z0-9_-]*)$", line)
        if example:
            line = line[:example.start()]
        position = 0
        for match in TOKEN.finditer(line):
            output.append(html.escape(line[position:match.start()]))
            output.append(token_html(match))
            position = match.end()
        output.append(html.escape(line[position:]) + "\n")
        if example:
            output.append('<code class="example">')
            in_example = True
    if in_example:
        output.append("</code>")
    missing = references - tags - EXTERNAL_TAGS.keys()
    if missing:
        raise ValueError("unknown help tags: " + ", ".join(sorted(missing)))
    return "".join(output), tags


def build(output):
    template = (ROOT / "docs/site/page.html").read_text()
    languages = {"en": "English", "zh": "中文"}
    rendered = {}
    for language, document in DOCUMENTS.items():
        body, tags = render_help((ROOT / document).read_text())
        rendered[language] = tags
        destination = output / language
        destination.mkdir(parents=True, exist_ok=True)
        title = "Help" if language == "en" else "帮助文档"
        page = template.replace("{language}", "zh-CN" if language == "zh" else "en")
        page = page.replace("{title}", title).replace("{body}", body)
        (destination / "vimoi.html").write_text(page)
    # Fail before deployment if a README points to an absent page or tag.
    for name in ("README.md", "README.zh-CN.md"):
        readme = (ROOT / name).read_text()
        if re.search(r"doc/vimoi\.(?:txt|cnx)#L\d+", readme):
            raise ValueError(f"{name}: use help-tag URLs instead of line numbers")
        for url in re.findall(r"\]\((" + re.escape(SITE) + r"[^)\s]+)\)", readme):
            parsed = urlsplit(url)
            page = parsed.path.removeprefix(urlsplit(SITE).path)
            language = page.split("/")[0]
            if language not in rendered or page != language + "/vimoi.html":
                raise ValueError(f"{name}: unknown help page: {url}")
            if parsed.fragment and unquote(parsed.fragment) not in rendered[language]:
                raise ValueError(f"{name}: unknown help tag: {url}")
    shutil.copyfile(ROOT / "docs/site/style.css", output / "style.css")
    links = " · ".join(f'<a href="{lang}/vimoi.html">{label}</a>' for lang, label in languages.items())
    (output / "index.html").write_text(
        '<!doctype html><html lang="en"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>vimoi.nvim</title><link rel="stylesheet" href="style.css">'
        '<main><h1>vimoi.nvim</h1><nav aria-label="Documentation language">'
        + links + '</nav></main></html>\n'
    )
    (output / ".nojekyll").touch()
    print(f"Built bilingual help in {output}; README links verified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "_site")
    build(parser.parse_args().output)
