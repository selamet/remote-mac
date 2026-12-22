#!/usr/bin/env python3
"""Draws the 1200x630 picture link previews show, in every language, into site/shots/<code>/og.jpg.

    python3 scripts/site-og.py

Each card is the site's headline in that language beside the Mac app's sharing tab, drawn by headless Chrome.
"""
import html
import json
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

CARD = """<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8">
<link href="https://fonts.googleapis.com/css2?family=Unbounded:wght@300;700;800&family=Urbanist:wght@600&display=block" rel="stylesheet">
<style>
html, body {{ margin: 0; width: 1200px; height: 630px; overflow: hidden; }}
body {{
  font-family: "Urbanist", system-ui, sans-serif; color: #111;
  background:
    radial-gradient(60% 70% at 0% 0%, #C7E5BB 0%, transparent 70%),
    radial-gradient(50% 50% at 45% 0%, #F4FBCF 0%, transparent 75%),
    radial-gradient(60% 70% at 100% 100%, #F9C9C0 0%, transparent 70%),
    radial-gradient(50% 60% at 100% 40%, #FDDDD7 0%, transparent 75%),
    #FBF3EC;
}}
.text {{ position: absolute; left: 72px; top: 70px; width: 520px; }}
.brand {{ display: flex; align-items: center; gap: 14px; font-family: "Unbounded", sans-serif; font-weight: 700; font-size: 26px; letter-spacing: -0.03em; }}
.brand svg {{ width: 56px; height: 56px; }}
.eyebrow {{ display: inline-block; margin-top: 64px; padding: 8px 16px; border-radius: 999px; background: #F7FA9E; font-weight: 600; font-size: 18px; letter-spacing: 0.08em; text-transform: uppercase; }}
h1 {{ font-family: "Unbounded", sans-serif; font-weight: 300; font-size: {size}px; line-height: 1.02; letter-spacing: -0.03em; margin: 26px 0 0; }}
h1 strong {{ display: block; font-weight: 800; }}
.shot {{ position: absolute; left: 640px; top: 96px; width: 720px; border-radius: 22px; box-shadow: 0 30px 60px rgba(17,17,17,0.18); }}
</style></head><body>
<div class="text">
  <div class="brand"><svg viewBox="0 0 100 100"><rect x="11" y="27" width="78" height="46" rx="23" fill="none" stroke="#399E8E" stroke-width="13" stroke-dasharray="2.3 3.1"/><rect x="37" y="43" width="26" height="14" rx="7" fill="#111"/></svg>Remote Mac</div>
  <span class="eyebrow">{eyebrow}</span>
  <h1>{headline}</h1>
</div>
<img class="shot" src="{shot}">
</body></html>
"""


def card(code, texts):
    headline = html.escape(texts["t006"]).replace("⟦", "<strong>").replace("⟧", "</strong>")
    # Longer headlines get a smaller size so every language stays within the left half.
    size = 64 if len(texts["t006"]) <= 30 else 54 if len(texts["t006"]) <= 42 else 46
    shot = (SITE / "shots" / code / "mac-share.webp").as_uri()
    return CARD.format(lang=code, eyebrow=html.escape(texts["t005"]), headline=headline, size=size, shot=shot)


def main():
    codes = sys.argv[1:] or [path.stem for path in sorted((SITE / "i18n").glob("*.json"))]
    with tempfile.TemporaryDirectory() as work:
        for code in codes:
            texts = json.loads((SITE / "i18n" / f"{code}.json").read_text(encoding="utf-8"))
            page = pathlib.Path(work) / f"{code}.html"
            page.write_text(card(code, texts), encoding="utf-8")
            png = pathlib.Path(work) / f"{code}.png"
            subprocess.run([CHROME, "--headless=new", "--hide-scrollbars", "--force-device-scale-factor=1",
                            "--window-size=1200,630", "--virtual-time-budget=8000", "--allow-file-access-from-files",
                            f"--screenshot={png}", page.as_uri()], check=True, capture_output=True)
            out = SITE / "shots" / code / "og.jpg"
            subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "82", str(png), "--out", str(out)],
                           check=True, capture_output=True)
            print(f"{code}: {out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
