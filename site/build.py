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
REPO = "https://github.com/selamet/remote-mac"
STORE_ID = "6850436465"
# Without a country: Apple sends each visitor to their own store.
STORE = f"https://apps.apple.com/app/id{STORE_ID}"
LANGUAGES = [("en", "English"), ("tr", "Türkçe"), ("de", "Deutsch"), ("es", "Español"), ("fr", "Français"),
             ("it", "Italiano"), ("pt-BR", "Português (Brasil)"), ("ru", "Русский"), ("ja", "日本語"),
             ("ko", "한국어"), ("zh-Hans", "简体中文")]
PAGES = ["index.html", "privacy.html"]
# Built in every language but kept out of the sitemap and search: the page a shared pairing link opens.
UNLISTED = ["pair.html"]
# Where a page is served when that differs from its file name.
PATHS = {"index.html": "", "pair.html": "pair/"}
# The locale link previews expect for each language.
LOCALES = {"en": "en_US", "tr": "tr_TR", "de": "de_DE", "es": "es_ES", "fr": "fr_FR", "it": "it_IT",
           "pt-BR": "pt_BR", "ru": "ru_RU", "ja": "ja_JP", "ko": "ko_KR", "zh-Hans": "zh_CN"}


def base(code):
    return "/" if code == "en" else f"/{code}/"


def address(code, page):
    return base(code) + PATHS.get(page, page)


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
    plain = html.escape(texts["t082"], quote=True)
    social = "\n".join([
        '<meta property="og:site_name" content="Remote Mac">',
        f'<meta property="og:locale" content="{LOCALES[code]}">',
        *(f'<meta property="og:locale:alternate" content="{LOCALES[other]}">' for other, _ in offered if other != code),
        f'<meta property="og:image" content="{ORIGIN}/shots/{shots}/og.jpg">',
        '<meta property="og:image:width" content="1200">',
        '<meta property="og:image:height" content="630">',
        f'<meta property="og:image:alt" content="{plain}">',
        '<meta name="twitter:card" content="summary_large_image">',
    ])
    schema = json.dumps({
        "@context": "https://schema.org",
        "@type": "SoftwareApplication",
        "name": "Remote Mac",
        "description": texts["t083"],
        "url": ORIGIN + address(code, page),
        "image": f"{ORIGIN}/shots/{shots}/og.jpg",
        "inLanguage": code,
        "applicationCategory": "UtilitiesApplication",
        "operatingSystem": "macOS 26, iOS 26, iPadOS 26",
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
        "license": "https://opensource.org/license/mit",
        "sameAs": [STORE, REPO],
    }, ensure_ascii=False, indent=1).replace("</", "<\\/")
    page_html = template.replace("/shots/{{lang}}/", f"/shots/{shots}/")
    for mark, value in [("{{lang}}", code), ("{{base}}", base(code)), ("{{store}}", STORE), ("{{scenes}}", code if (ROOT / "shots" / code / "scenes").is_dir() else "en"), ("{{storeid}}", STORE_ID), ("{{repo}}", REPO), ("{{url}}", ORIGIN + address(code, page)),
                        ("{{alternates}}", alternates), ("{{languages}}", menu), ("{{social}}", social),
                        ("{{schema}}", f'<script type="application/ld+json">\n{schema}\n</script>')]:
        page_html = page_html.replace(mark, value)
    page_html = re.sub(r"\{\{(t\d+)\}\}", text, page_html)
    left = re.findall(r"\{\{[^}]*\}\}", page_html)
    assert not left, f"{code}/{page}: unfilled {left[:3]}"
    return page_html


def app_version():
    """The Mac app's version, as its Info.plist states it."""
    import plistlib
    with open(ROOT.parent / "scripts/Info.plist", "rb") as plist:
        return plistlib.load(plist)["CFBundleShortVersionString"]


def sitemap(offered):
    """Every page once, each naming its copies in the other languages."""
    lines = ['<?xml version="1.0" encoding="UTF-8"?>',
             '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for page in PAGES:
        others = "".join(
            f'\n    <xhtml:link rel="alternate" hreflang="{other}" href="{ORIGIN}{address(other, page)}"/>'
            for other, _ in offered)
        others += f'\n    <xhtml:link rel="alternate" hreflang="x-default" href="{ORIGIN}{address("en", page)}"/>'
        for code, _ in offered:
            lines.append(f"  <url>\n    <loc>{ORIGIN}{address(code, page)}</loc>{others}\n  </url>")
    lines.append("</urlset>")
    return "\n".join(lines) + "\n"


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
    for page in PAGES + UNLISTED:
        template = (ROOT / "src" / page).read_text(encoding="utf-8")
        for code, table in tables.items():
            target = OUT / address(code, page).lstrip("/")
            if address(code, page).endswith("/"):
                target = target / "index.html"
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(render(template, table, code, page, offered), encoding="utf-8")
    # The address the privacy page had while the site was Turkish only; the apps' store listing points at it.
    shutil.copy(OUT / "tr/privacy.html", OUT / "gizlilik.html")
    (OUT / "sitemap.xml").write_text(sitemap(offered), encoding="utf-8")
    (OUT / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {ORIGIN}/sitemap.xml\n", encoding="utf-8")
    for name in ["site.css", "site.js", "favicon.svg", "apple-touch-icon.png", "install.sh"]:
        shutil.copy(ROOT / name, OUT / name)
    # The terminal picture the documentation uses too.
    shutil.copy(ROOT.parent / "docs/images/cli.svg", OUT / "cli.svg")
    shutil.copytree(ROOT / "shots", OUT / "shots")
    # Lets the iPhone and iPad app open /pair links itself instead of the browser.
    shutil.copytree(ROOT / "well-known", OUT / ".well-known")
    if (ROOT / "RemoteMac.dmg").exists():
        shutil.copy(ROOT / "RemoteMac.dmg", OUT / "RemoteMac.dmg")
        # The same image under its version: Homebrew's cask pins a version and the image's checksum.
        shutil.copy(ROOT / "RemoteMac.dmg", OUT / f"RemoteMac-{app_version()}.dmg")
        # What `remote-mac update` and the app's new-version notice read.
        import hashlib
        digest = hashlib.sha256((ROOT / "RemoteMac.dmg").read_bytes()).hexdigest()
        (OUT / "version.json").write_text(json.dumps({
            "version": app_version(), "url": f"{ORIGIN}/RemoteMac-{app_version()}.dmg", "sha256": digest}) + "\n")
    print(f"built {len(tables)} languages into {OUT}")


if __name__ == "__main__":
    main()
