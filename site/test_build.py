"""Checks the built site for what search engines and link previews read: cd site && python3 -m unittest test_build"""
import json
import pathlib
import re
import sys
import unittest
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
import build  # noqa: E402

OUT = build.OUT
CODES = [code for code, _ in build.LANGUAGES]


def page(code, name="index.html"):
    path = OUT / build.address(code, name).lstrip("/")
    if name == "index.html":
        path = path / "index.html"
    return path.read_text(encoding="utf-8")


def meta(html, prop):
    found = re.search(rf'<meta (?:property|name)="{re.escape(prop)}" content="([^"]*)">', html)
    return found and found.group(1)


class BuiltSite(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        build.main()

    def test_the_store_and_the_repository_are_linked_and_nothing_is_coming_soon(self):
        for code in CODES:
            home, pair = page(code), (OUT / build.address(code, "pair.html").lstrip("/") / "index.html").read_text(encoding="utf-8")
            self.assertEqual(home.count(f'class="pill" href="{build.STORE}"'), 2, code)
            self.assertIn(f'class="pill" href="{build.STORE}"', pair)
            self.assertIn(f'class="pill" href="{build.REPO}"', home)
            self.assertNotIn("pill soon", home + pair)

    def test_robots_allow_everything_and_name_the_sitemap(self):
        robots = (OUT / "robots.txt").read_text()
        self.assertIn("User-agent: *", robots)
        self.assertIn("Allow: /", robots)
        self.assertNotIn("Disallow: /\n", robots)
        self.assertIn(f"Sitemap: {build.ORIGIN}/sitemap.xml", robots)

    def test_the_sitemap_lists_every_page_with_its_other_languages(self):
        tree = ET.parse(OUT / "sitemap.xml").getroot()
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9", "x": "http://www.w3.org/1999/xhtml"}
        entries = tree.findall("s:url", ns)
        self.assertEqual(len(entries), len(CODES) * len(build.PAGES))
        locations = {entry.find("s:loc", ns).text for entry in entries}
        self.assertIn(f"{build.ORIGIN}/", locations)
        self.assertIn(f"{build.ORIGIN}/tr/privacy.html", locations)
        self.assertNotIn(f"{build.ORIGIN}/gizlilik.html", locations)
        for entry in entries:
            languages = {link.get("hreflang") for link in entry.findall("x:link", ns)}
            self.assertEqual(languages, set(CODES) | {"x-default"})

    def test_every_page_has_a_share_picture_that_exists(self):
        for code in CODES:
            for name in build.PAGES:
                html = page(code, name)
                image = meta(html, "og:image")
                self.assertTrue(image and image.startswith(build.ORIGIN + "/"), (code, name))
                self.assertTrue((OUT / image[len(build.ORIGIN) + 1:]).is_file(), image)
                self.assertEqual(meta(html, "og:image:width"), "1200")
                self.assertEqual(meta(html, "og:image:height"), "630")
                self.assertTrue(meta(html, "og:image:alt"), (code, name))
                self.assertEqual(meta(html, "twitter:card"), "summary_large_image")
                self.assertEqual(meta(html, "og:site_name"), "Remote Mac")

    def test_each_language_names_its_locale_and_the_others(self):
        for code in CODES:
            html = page(code)
            own = meta(html, "og:locale")
            self.assertRegex(own, r"^[a-z]{2}_[A-Z]{2}$")
            others = re.findall(r'<meta property="og:locale:alternate" content="([^"]*)">', html)
            self.assertEqual(len(others), len(CODES) - 1)
            self.assertNotIn(own, others)

    def test_the_home_page_describes_the_app_for_search_engines(self):
        for code in CODES:
            html = page(code)
            block = re.search(r'<script type="application/ld\+json">(.*?)</script>', html, re.S)
            self.assertTrue(block, code)
            data = json.loads(block.group(1))
            self.assertEqual(data["@type"], "SoftwareApplication")
            self.assertEqual(data["name"], "Remote Mac")
            self.assertEqual(data["offers"]["price"], "0")
            self.assertEqual(data["inLanguage"], code)
            self.assertTrue(data["description"])
            # Made-up ratings get a site penalised; only what is true goes in.
            self.assertNotIn("aggregateRating", data)

    def test_phones_get_an_icon_for_the_home_screen(self):
        html = page("en")
        self.assertIn('<link rel="apple-touch-icon" href="/apple-touch-icon.png">', html)
        self.assertTrue((OUT / "apple-touch-icon.png").is_file())

    def test_the_server_compresses_and_caches_pictures(self):
        caddy = (ROOT / "Caddyfile").read_text()
        self.assertIn("encode zstd gzip", caddy)
        self.assertIn("Cache-Control", caddy)


if __name__ == "__main__":
    unittest.main()
