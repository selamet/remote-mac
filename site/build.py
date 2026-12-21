#!/usr/bin/env python3
"""Builds the site into site/public: one copy of each page per language, from src/ and i18n/.

    python3 site/build.py

English is served at /, every other language under /<code>/. Texts live in i18n/<code>.json; ⟦ ⟧ in a
text marks the part set in bold. Pictures come from shots/<code>/ (see scripts/site-shots.sh).
"""
import html, json, pathlib, re, shutil

ROOT = pathlib.Path(__file__).resolve().parent
OUT = ROOT / "public"
ORIGIN = "https://remotemac.selamet.dev"
LANGUAGES = [("en", "English"), ("tr", "Türkçe"), ("de", "Deutsch"), ("es", "Español"), ("fr", "Français"),
             ("it", "Italiano"), ("pt-BR", "Português (Brasil)"), ("ru", "Русский"), ("ja", "日本語"),
             ("ko", "한국어"), ("zh-Hans", "简体中文")]
PAGES = ["index.html", "privacy.html"]


def base(code):
    return "/" if code == "en" else f"/{code}/"


def address(code, page):
    return base(code) + ("" if page == "index.html" else page)


def render(template, texts, code, page, offered):
    def text(match):
        value = html.escape(texts[match.group(1)], quote=True)
        return value.replace("⟦", "<strong>").replace("⟧", "</strong>")

    alternates = "\n".join(
        f'<link rel="alternate" hreflang="{other}" href="{ORIGIN}{address(other, page)}">' for other, _ in offered)
    alternates += f'\n<link rel="alternate" hreflang="x-default" href="{ORIGIN}{address("en", page)}">'
    alternates += f'\n<link rel="canonical" href="{ORIGIN}{address(code, page)}">'
    name = dict(LANGUAGES)[code]
    links = "".join(
        f'<a href="{address(other, page)}" hreflang="{other}" lang="{other}"{" aria-current=\"true\"" if other == code else ""}>{label}</a>'
        for other, label in offered)
    menu = (f'<details class="lang"><summary><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/>'
            f'<path d="M3 12h18M12 3c3 3.2 3 14.8 0 18M12 3c-3 3.2-3 14.8 0 18"/></svg><span>{name}</span></summary>'
            f'<div>{links}</div></details>')
    shots = code if (ROOT / "shots" / code).is_dir() else "en"
    page_html = template.replace("/shots/{{lang}}/", f"/shots/{shots}/")
    for mark, value in [("{{lang}}", code), ("{{base}}", base(code)), ("{{url}}", ORIGIN + address(code, page)),
                        ("{{alternates}}", alternates), ("{{languages}}", menu)]:
        page_html = page_html.replace(mark, value)
    page_html = re.sub(r"\{\{(t\d+)\}\}", text, page_html)
    left = re.findall(r"\{\{[^}]*\}\}", page_html)
    assert not left, f"{code}/{page}: unfilled {left[:3]}"
    return page_html


def main():
    source = json.loads((ROOT / "i18n/tr.json").read_text(encoding="utf-8"))
    tables = {}
    for code, _ in LANGUAGES:
        path = ROOT / "i18n" / f"{code}.json"
        if not path.exists():
            print(f"skipping {code}: no i18n/{code}.json")
            continue
        table = json.loads(path.read_text(encoding="utf-8"))
        for key, text in source.items():
            assert table.get(key), f"{code}: {key} is missing"
            assert table[key].count("⟦") == text.count("⟦") == table[key].count("⟧"), f"{code}: bold marks differ in {key}"
        tables[code] = table
    offered = [(code, name) for code, name in LANGUAGES if code in tables]

    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir()
    for page in PAGES:
        template = (ROOT / "src" / page).read_text(encoding="utf-8")
        for code, table in tables.items():
            target = OUT / address(code, "index.html" if page == "index.html" else page).lstrip("/")
            if page == "index.html":
                target = target / "index.html"
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(render(template, table, code, page, offered), encoding="utf-8")
    # The address the privacy page had while the site was Turkish only; the apps' store listing points at it.
    shutil.copy(OUT / "tr/privacy.html", OUT / "gizlilik.html")
    for name in ["site.css", "site.js", "favicon.svg"]:
        shutil.copy(ROOT / name, OUT / name)
    shutil.copytree(ROOT / "shots", OUT / "shots")
    if (ROOT / "RemoteMac.dmg").exists():
        shutil.copy(ROOT / "RemoteMac.dmg", OUT / "RemoteMac.dmg")
    print(f"built {len(tables)} languages into {OUT}")


if __name__ == "__main__":
    main()
