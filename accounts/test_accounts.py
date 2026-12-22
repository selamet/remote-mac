"""Tests for the account service, run over real HTTP on localhost: cd accounts && python3 -m unittest test_accounts"""
import base64
import hashlib
import http.client
import json
import os
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import accounts_server as accounts  # noqa: E402


class Outbox:
    """Stands in for the mail service and keeps what would have been sent."""

    def __init__(self):
        self.sent = []
        self.languages = []

    def send_code(self, email, code, language="en"):
        self.sent.append((email, code))
        self.languages.append(language)

    def code(self, email):
        return [c for e, c in self.sent if e == email.strip().lower()][-1]


def key(seed):
    return base64.b64encode(bytes([seed]) * 32).decode()


def device(name="Selamet iPhone", kind="iphone", seed=1):
    return {"name": name, "kind": kind, "key": key(seed)}


# A key made for these tests only; it signs nothing outside them.
APPLE_N = int(
    "a624e8228cba449098e3b0d58fe38638f6e54969ea7f8b3fbc82ffbd1d6be78e860ad8e13ef5f78c419255e3b4f9e86f12b3fd3834464d6ac3365485665647d55126b1e16e2a36991bd55a747035d0756a34d639e4ab3ba3f8e20139de3eb66dd4d39557448dd6a176d58f095f445291dcd0e259ba3358fd5ad826c138924477064ea105d9563825ce04c14a8547afee8be0bbad12e85b05b97f34df1478717b318be40625415e4b6d1ae82096b38b2c328f2a65fe60a95522fb94ae43d24b7297f942ce668d36aa7458395bfcdfdc84e537d42635a7bc79fa8e115c22b25aef72370550334199b4be87371a66106e3cfec77a2571c304a2c816b4aa34ad5827",
    16,
)
APPLE_D = int(
    "36d40c2546b2bba8ca43ad9a34a35daa93d3c3dfe7aa928e048c689004d314b5e48754de3474606e913f150811b3bd2056983e52db716ddff32f0d427eacaf84f6846204666218e57b197401e3fbe660b11d61aaf64b09e20962b00be44b66d1a4fff4133a04e2d5230dc3e7d060102da1a4ef65b3fc78fc170c28f1efd4d931b419e06fae150b8f5c43de8c221d9e7104bed764568a50f73bf8e96ccc4817356ba5a7d48325a80adf37a1b8713a272cf2b547616ce1dd10e75f9d0310ec645f6cd1ce742ff21873b88226dc36338f0858eb333f1eeaad819991f7dfbf1afc3ccd993246c16bf94cafa86552fb0c9aff1279ec44e5fb3965a1f0da8b87e9b909",
    16,
)
BUNDLE = "com.example.remotemac"


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def apple_keys(n=APPLE_N, kid="test-key"):
    return [{"kty": "RSA", "kid": kid, "alg": "RS256", "n": b64url(n.to_bytes(256, "big")), "e": "AQAB"}]


def apple_token(device_key, now, kid="test-key", alg="RS256", d=APPLE_D, **changes):
    claims = {
        "iss": "https://appleid.apple.com",
        "aud": BUNDLE,
        "exp": now + 600,
        "iat": now,
        "sub": "001234.abcdef",
        "email": "a@example.com",
        "email_verified": "true",
        "nonce": hashlib.sha256(base64.b64decode(device_key)).hexdigest(),
    }
    claims.update(changes)
    claims = {k: v for k, v in claims.items() if v is not None}
    signed = b64url(json.dumps({"alg": alg, "kid": kid}).encode()) + "." + b64url(json.dumps(claims).encode())
    digest = hashlib.sha256(signed.encode()).digest()
    padded = b"\x00\x01" + b"\xff" * (256 - 3 - 19 - 32) + b"\x00" + accounts.SHA256_PREFIX + digest
    signature = pow(int.from_bytes(padded, "big"), d, APPLE_N).to_bytes(256, "big")
    return signed + "." + b64url(signature)


class AppleTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.now = 1_000_000.0
        self.outbox = Outbox()
        self.fetches = 0

        def fetch():
            self.fetches += 1
            return apple_keys()

        self.apple = accounts.AppleVerifier([BUNDLE], fetch=fetch, clock=lambda: self.now)
        self.service = accounts.Accounts(
            os.path.join(self.dir.name, "accounts.db"), self.outbox, clock=lambda: self.now, apple=self.apple
        )

    def tearDown(self):
        self.service.close()
        self.dir.cleanup()

    def device(self, seed=1, kind="iphone"):
        return {"name": "Phone", "kind": kind, "key": key(seed)}

    def refused(self, token, device=None):
        with self.assertRaises(accounts.Refusal) as caught:
            self.service.apple_sign_in(token, device or self.device())
        return caught.exception.status, caught.exception.body["error"]

    def test_a_genuine_token_signs_the_device_in(self):
        result = self.service.apple_sign_in(apple_token(key(1), self.now), self.device())
        self.assertEqual(result["email"], "a@example.com")
        profile = self.service.me(result["token"])
        self.assertEqual([d["name"] for d in profile["devices"]], ["Phone"])

    def test_the_same_email_is_the_same_account_however_it_signed_in(self):
        self.service.start("a@example.com", "1.1.1.1")
        mailed = self.service.verify("a@example.com", self.outbox.code("a@example.com"), self.device(2, "mac-host"))
        self.service.apple_sign_in(apple_token(key(1), self.now, email="A@Example.com"), self.device())
        self.assertEqual(len(self.service.me(mailed["token"])["devices"]), 2)

    def test_the_apple_person_stays_the_same_account_when_their_address_changes(self):
        first = self.service.apple_sign_in(apple_token(key(1), self.now), self.device(1))
        self.service.apple_sign_in(apple_token(key(2), self.now, email="new@example.com"), self.device(2))
        self.assertEqual(len(self.service.me(first["token"])["devices"]), 2)
        self.assertEqual(self.service.me(first["token"])["email"], "a@example.com")

    def test_a_token_made_for_another_device_is_refused(self):
        self.assertEqual(self.refused(apple_token(key(9), self.now)), (401, "bad_apple_token"))

    def test_a_token_signed_by_someone_else_is_refused(self):
        self.assertEqual(self.refused(apple_token(key(1), self.now, d=APPLE_D ^ 2)), (401, "bad_apple_token"))

    def test_tokens_that_do_not_hold_up_are_refused(self):
        for changes in (
            {"aud": "com.someone.else"},
            {"iss": "https://example.com"},
            {"exp": self.now - 1},
            {"email_verified": "false"},
            {"email": None},
            {"sub": None},
            {"nonce": None},
            {"alg": "none"},
            {"alg": "HS256"},
            {"kid": "unknown"},
        ):
            with self.subTest(changes):
                self.assertEqual(self.refused(apple_token(key(1), self.now, **changes)), (401, "bad_apple_token"))

    def test_things_that_are_not_tokens_are_refused(self):
        good = apple_token(key(1), self.now)
        for token in (None, 7, "", "a.b", "a.b.c", good + "x", good.split(".")[0] + ".e30." + good.split(".")[2], "." * 3):
            with self.subTest(token):
                self.assertEqual(self.refused(token), (401, "bad_apple_token"))

    def test_a_weak_key_is_not_trusted(self):
        small = 0xC5F1  # far too short to carry a signature
        apple = accounts.AppleVerifier([BUNDLE], fetch=lambda: apple_keys(n=small), clock=lambda: self.now)
        with self.assertRaises(accounts.Refusal):
            apple.claims(apple_token(key(1), self.now))

    def test_apples_keys_are_fetched_once_and_again_only_for_a_key_not_seen(self):
        self.service.apple_sign_in(apple_token(key(1), self.now), self.device(1))
        self.service.apple_sign_in(apple_token(key(2), self.now), self.device(2))
        self.assertEqual(self.fetches, 1)
        self.refused(apple_token(key(1), self.now, kid="unknown"))
        self.assertEqual(self.fetches, 1)  # the keys were only just fetched
        self.now += 61
        self.refused(apple_token(key(1), self.now, kid="unknown"))
        self.refused(apple_token(key(1), self.now, kid="unknown"))
        self.assertEqual(self.fetches, 2)  # asking again is held back for a minute

    def test_keys_that_cannot_be_fetched_are_a_failure_of_ours_not_a_bad_token(self):
        def fail():
            raise OSError("no route")

        self.apple.fetch = fail
        self.assertEqual(self.refused(apple_token(key(1), self.now)), (502, "apple_unreachable"))

    def test_a_bad_device_is_refused_before_anything_else(self):
        self.assertEqual(self.refused(apple_token(key(1), self.now), {"name": "x", "kind": "toaster", "key": key(1)})[0], 400)

    def test_deleting_the_account_forgets_the_apple_person(self):
        first = self.service.apple_sign_in(apple_token(key(1), self.now), self.device())
        self.service.delete_account(first["token"])
        again = self.service.apple_sign_in(apple_token(key(1), self.now, email="new@example.com"), self.device())
        self.assertEqual(again["email"], "new@example.com")

    def test_every_app_is_let_in_by_default(self):
        # The Mac app, the iOS app, and the two earlier Mac apps it replaced, for copies still installed.
        self.assertEqual(
            set(accounts.apple_audiences({})),
            {
                "com.selametsamli.remotemac",
                "com.selametsamli.remotemac.ios",
                "com.selametsamli.remotemac.host",
                "com.selametsamli.remotemac.client",
            },
        )
        self.assertEqual(accounts.apple_audiences({"APPLE_AUDIENCES": "a.b, c.d,"}), ["a.b", "c.d"])

    def test_a_token_for_any_listed_app_is_good_and_for_another_is_not(self):
        apple = accounts.AppleVerifier(["one.app", "two.app"], fetch=apple_keys, clock=lambda: self.now)
        self.assertEqual(apple.claims(apple_token(key(1), self.now, aud="two.app"))["aud"], "two.app")
        with self.assertRaises(accounts.Refusal):
            apple.claims(apple_token(key(1), self.now, aud="three.app"))

    def test_without_apple_set_up_the_door_is_closed(self):
        plain = accounts.Accounts(os.path.join(self.dir.name, "plain.db"), self.outbox, clock=lambda: self.now)
        with self.assertRaises(accounts.Refusal) as caught:
            plain.apple_sign_in(apple_token(key(1), self.now), self.device())
        self.assertEqual(caught.exception.status, 404)
        plain.close()


class MailTests(unittest.TestCase):
    def test_the_mail_carries_the_code_as_text_and_in_the_apps_look(self):
        message = accounts.code_message("Remote Mac <remotemac@selamet.dev>", "a@example.com", "048213", "tr")
        self.assertEqual(message["from"], "Remote Mac <remotemac@selamet.dev>")
        self.assertEqual(message["to"], ["a@example.com"])
        self.assertIn("048213", message["subject"])
        self.assertIn("048213", message["text"])
        self.assertIn("10 dakika", message["text"])
        html = message["html"]
        self.assertIn("048213", html)
        self.assertIn("Remote Mac", html)
        self.assertIn("10 dakika", html)
        # Mail programs drop style sheets and scripts, and remote pictures are often blocked.
        for unwanted in ("<script", "<link", "<img", "<style"):
            self.assertNotIn(unwanted, html)
        self.assertIn('lang="tr"', html)

    def test_the_mail_is_signed_with_the_sites_regex_mark(self):
        html = accounts.code_message("x@selamet.dev", "a@example.com", "123456")["html"]
        self.assertIn(">.{9}<", html)
        self.assertIn('href="https://selamet.dev"', html)
        self.assertNotIn(">selamet.dev<", html)

    def test_the_page_below_the_mail_continues_in_the_colour_the_background_ends_on(self):
        import re

        html = accounts.code_message("x@selamet.dev", "a@example.com", "123456")["html"]
        last = re.search(r"linear-gradient\([^)]*(#[0-9A-F]{6}) 100%\)", html).group(1)
        self.assertIn(f'<body style="margin:0;padding:0;background-color:{last};">', html)

    def test_the_mail_has_no_emoji(self):
        for language in accounts.MAIL_LANGUAGES:
            message = accounts.code_message("x@selamet.dev", "a@example.com", "123456", language)
            for text in (message["subject"], message["text"], message["html"]):
                self.assertFalse(any(ord(c) >= 0x1F000 or 0x2600 <= ord(c) <= 0x27BF for c in text), language)

    def test_the_mail_is_written_in_each_of_the_apps_languages(self):
        self.assertEqual(
            set(accounts.MAIL_LANGUAGES),
            {"en", "tr", "de", "es", "fr", "it", "pt-BR", "ru", "ja", "ko", "zh-Hans"},
        )
        turkish = accounts.code_message("x@selamet.dev", "a@example.com", "048213", "tr")
        for language in accounts.MAIL_LANGUAGES:
            message = accounts.code_message("x@selamet.dev", "a@example.com", "048213", language)
            for part in ("subject", "text", "html"):
                self.assertIn("048213", message[part], language)
            self.assertIn(f'<html lang="{language}">', message["html"])
            self.assertIn("10", message["text"], language)
            self.assertNotIn("{", message["subject"] + message["text"], language)
            if language != "tr":
                self.assertNotEqual(message["subject"], turkish["subject"], language)
                self.assertNotIn("giriş", message["html"], language)

    def test_a_language_nobody_offers_gets_the_english_mail(self):
        english = accounts.code_message("x@selamet.dev", "a@example.com", "123456", "en")
        self.assertEqual(accounts.code_message("x@selamet.dev", "a@example.com", "123456", "xx"), english)

    def test_the_mail_language_is_the_one_picked_in_the_app_first(self):
        self.assertEqual(accounts.mail_language("de", "fr-FR,fr;q=0.9"), "de")
        self.assertEqual(accounts.mail_language("zh-Hans", None), "zh-Hans")
        self.assertEqual(accounts.mail_language("PT-br", None), "pt-BR")

    def test_without_a_pick_the_mail_follows_the_devices_languages(self):
        self.assertEqual(accounts.mail_language(None, "fr-FR,fr;q=0.9,en;q=0.8"), "fr")
        self.assertEqual(accounts.mail_language(None, "en;q=0.5, ja-JP;q=0.9"), "ja")
        self.assertEqual(accounts.mail_language(None, "tr-TR"), "tr")
        self.assertEqual(accounts.mail_language(None, "pt-PT"), "pt-BR")
        self.assertEqual(accounts.mail_language(None, "zh-Hans-CN"), "zh-Hans")
        self.assertEqual(accounts.mail_language(None, "zh-CN"), "zh-Hans")
        self.assertEqual(accounts.mail_language("xx", "ko-KR"), "ko")

    def test_traditional_chinese_is_not_mistaken_for_simplified(self):
        self.assertEqual(accounts.mail_language(None, "zh-Hant-TW,zh-TW;q=0.9"), "en")
        self.assertEqual(accounts.mail_language(None, "zh-TW,ja;q=0.5"), "ja")

    def test_nothing_usable_means_english(self):
        for header in (None, "", "*", "xx-YY", ";;;q=,", "de;q=0", 7):
            self.assertEqual(accounts.mail_language(None, header), "en", header)
        self.assertEqual(accounts.mail_language(12, None), "en")


class AccountTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.dir.name, "accounts.db")
        self.now = 1_000_000.0
        self.outbox = Outbox()
        self.service = accounts.Accounts(self.path, self.outbox, clock=lambda: self.now)
        self.server = accounts.serve(self.service, "127.0.0.1", 0)
        self.port = self.server.server_address[1]

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.service.close()
        self.dir.cleanup()

    def call(self, method, path, body=None, token=None, raw=None, address=None, language=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        headers = {}
        if language:
            headers["Accept-Language"] = language
        if token:
            headers["Authorization"] = "Bearer " + token
        if address:
            headers["X-Forwarded-For"] = address
        data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
        if data is not None:
            headers["Content-Type"] = "application/json"
        connection.request(method, path, body=data, headers=headers)
        response = connection.getresponse()
        text = response.read()
        connection.close()
        return response.status, (json.loads(text) if text else None)

    def dump(self):
        connection = sqlite3.connect(self.path)
        try:
            return "\n".join(connection.iterdump())
        finally:
            connection.close()

    def sign_in(self, email="selamet@example.com", **kwargs):
        status, _ = self.call("POST", "/v1/auth/start", {"email": email})
        self.assertEqual(status, 200)
        status, body = self.call(
            "POST", "/v1/auth/verify", {"email": email, "code": self.outbox.code(email), "device": device(**kwargs)}
        )
        self.assertEqual(status, 200, body)
        return body

    # Signing in

    def test_the_emailed_code_signs_a_device_in(self):
        body = self.sign_in()
        self.assertEqual(body["email"], "selamet@example.com")
        self.assertEqual(len(self.outbox.code("selamet@example.com")), 6)
        status, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual(status, 200)
        self.assertEqual(me["email"], "selamet@example.com")
        self.assertEqual([d["name"] for d in me["devices"]], ["Selamet iPhone"])
        self.assertTrue(me["devices"][0]["current"])
        self.assertEqual(me["devices"][0]["id"], body["device_id"])

    def test_the_address_is_one_account_however_it_is_typed(self):
        first = self.sign_in("Selamet@Example.com ")
        self.now += 120
        second = self.sign_in("selamet@example.com", name="Mac mini", kind="mac-host", seed=2)
        _, me = self.call("GET", "/v1/me", token=second["token"])
        self.assertEqual(first["email"], "selamet@example.com")
        self.assertEqual(sorted(d["name"] for d in me["devices"]), ["Mac mini", "Selamet iPhone"])

    def test_a_wrong_code_is_refused(self):
        self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        right = self.outbox.code("a@example.com")
        wrong = "000000" if right != "000000" else "111111"
        status, body = self.call("POST", "/v1/auth/verify", {"email": "a@example.com", "code": wrong, "device": device()})
        self.assertEqual((status, body["error"]), (401, "wrong_code"))

    def test_a_code_stops_working_after_ten_minutes(self):
        self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.now += 601
        status, body = self.call(
            "POST", "/v1/auth/verify", {"email": "a@example.com", "code": self.outbox.code("a@example.com"), "device": device()}
        )
        self.assertEqual((status, body["error"]), (401, "wrong_code"))

    def test_a_code_stops_working_after_five_wrong_guesses(self):
        self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        right = self.outbox.code("a@example.com")
        wrong = "000000" if right != "000000" else "111111"
        for _ in range(5):
            self.call("POST", "/v1/auth/verify", {"email": "a@example.com", "code": wrong, "device": device()})
        status, _ = self.call("POST", "/v1/auth/verify", {"email": "a@example.com", "code": right, "device": device()})
        self.assertEqual(status, 401)

    def test_a_code_works_once(self):
        self.sign_in("a@example.com")
        status, _ = self.call(
            "POST", "/v1/auth/verify", {"email": "a@example.com", "code": self.outbox.code("a@example.com"), "device": device(seed=2)}
        )
        self.assertEqual(status, 401)

    def test_a_second_code_within_a_minute_is_refused(self):
        self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        status, body = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual((status, body["error"]), (429, "too_soon"))
        self.assertEqual(len(self.outbox.sent), 1)
        self.now += 61
        status, _ = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.outbox.sent), 2)

    def test_one_address_cannot_ask_for_codes_without_end(self):
        for index in range(accounts.CODES_PER_ADDRESS_PER_HOUR):
            status, _ = self.call("POST", "/v1/auth/start", {"email": f"p{index}@example.com"}, address="203.0.113.9")
            self.assertEqual(status, 200)
        status, body = self.call("POST", "/v1/auth/start", {"email": "last@example.com"}, address="203.0.113.9")
        self.assertEqual((status, body["error"]), (429, "too_many"))
        status, _ = self.call("POST", "/v1/auth/start", {"email": "other@example.com"}, address="203.0.113.10")
        self.assertEqual(status, 200)

    def test_what_is_not_an_email_address_is_refused(self):
        for bad in ["", "selamet", "a@b", "a b@example.com", "x" * 250 + "@example.com", 7]:
            status, body = self.call("POST", "/v1/auth/start", {"email": bad})
            self.assertEqual((status, body["error"]), (400, "bad_email"), bad)
        self.assertEqual(self.outbox.sent, [])

    def test_a_device_must_have_a_name_a_known_kind_and_a_32_byte_key(self):
        bads = [
            {"name": "", "kind": "iphone", "key": key(1)},
            {"name": "x" * 61, "kind": "iphone", "key": key(1)},
            {"name": "Phone", "kind": "toaster", "key": key(1)},
            {"name": "Phone", "kind": "iphone", "key": "short"},
            "phone",
        ]
        for index, bad in enumerate(bads):
            email = f"d{index}@example.com"
            self.call("POST", "/v1/auth/start", {"email": email})
            status, body = self.call("POST", "/v1/auth/verify", {"email": email, "code": self.outbox.code(email), "device": bad})
            self.assertEqual((status, body["error"]), (400, "bad_device"), bad)

    def test_the_code_is_mailed_in_the_language_the_app_asked_for(self):
        self.call("POST", "/v1/auth/start", {"email": "a@example.com", "language": "ja"})
        self.assertEqual(self.outbox.languages[-1], "ja")

    def test_the_code_mail_follows_the_request_languages_without_a_pick(self):
        self.call("POST", "/v1/auth/start", {"email": "b@example.com"}, language="de-DE,de;q=0.9")
        self.assertEqual(self.outbox.languages[-1], "de")
        self.call("POST", "/v1/auth/start", {"email": "c@example.com"})
        self.assertEqual(self.outbox.languages[-1], "en")

    def test_a_code_that_could_not_be_mailed_is_not_held_against_the_person(self):
        def fail(email, code, language):
            raise OSError("mail service said no")

        self.outbox.send_code = fail
        status, body = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual((status, body["error"]), (502, "mail_failed"))
        del self.outbox.send_code
        status, _ = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.outbox.sent), 1)

    def test_apple_sign_in_is_reached_over_http(self):
        self.service.apple = accounts.AppleVerifier([BUNDLE], fetch=apple_keys, clock=lambda: self.now)
        device = {"name": "Phone", "kind": "iphone", "key": key(1)}
        status, body = self.call("POST", "/v1/auth/apple", {"identity_token": apple_token(key(1), self.now), "device": device})
        self.assertEqual((status, body["email"]), (200, "a@example.com"))
        status, body = self.call("POST", "/v1/auth/apple", {"identity_token": "nonsense", "device": device})
        self.assertEqual((status, body["error"]), (401, "bad_apple_token"))

    # What is kept

    def test_neither_the_code_nor_the_token_is_stored_as_sent(self):
        body = self.sign_in("a@example.com")
        self.call("POST", "/v1/auth/start", {"email": "b@example.com"})
        dump = self.dump()
        self.assertNotIn(body["token"], dump)
        self.assertNotIn(self.outbox.code("b@example.com"), dump)

    def test_accounts_outlive_a_restart(self):
        body = self.sign_in()
        self.service.close()
        self.service = accounts.Accounts(self.path, self.outbox, clock=lambda: self.now)
        self.server.shutdown()
        self.server.server_close()
        self.server = accounts.serve(self.service, "127.0.0.1", 0)
        self.port = self.server.server_address[1]
        status, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual((status, me["email"]), (200, "selamet@example.com"))

    # Devices

    def test_signing_in_again_from_the_same_device_replaces_it(self):
        first = self.sign_in()
        self.now += 120
        second = self.sign_in(name="Renamed iPhone")
        _, me = self.call("GET", "/v1/me", token=second["token"])
        self.assertEqual([d["name"] for d in me["devices"]], ["Renamed iPhone"])
        status, _ = self.call("GET", "/v1/me", token=first["token"])
        self.assertEqual(status, 401)

    def test_a_mac_records_where_it_waits_at_the_relay(self):
        body = self.sign_in(name="Mac mini", kind="mac-host")
        relay_id = base64.b64encode(b"R" * 16).decode()
        status, _ = self.call("PUT", "/v1/device", {"name": "Mac at home", "relay_id": relay_id}, token=body["token"])
        self.assertEqual(status, 200)
        _, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual((me["devices"][0]["name"], me["devices"][0]["relay_id"]), ("Mac at home", relay_id))
        status, error = self.call("PUT", "/v1/device", {"relay_id": "nope"}, token=body["token"])
        self.assertEqual((status, error["error"]), (400, "bad_device"))

    def test_a_mac_can_start_and_stop_being_one_that_is_controlled(self):
        body = self.sign_in("a@example.com", name="MacBook", kind="mac")
        status, _ = self.call("PUT", "/v1/device", {"kind": "mac-host"}, token=body["token"])
        self.assertEqual(status, 200)
        _, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual(me["devices"][0]["kind"], "mac-host")
        status, _ = self.call("PUT", "/v1/device", {"kind": "mac"}, token=body["token"])
        self.assertEqual(status, 200)
        _, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual(me["devices"][0]["kind"], "mac")

    def test_only_a_mac_changes_kind_and_only_to_a_kind_of_mac(self):
        mac = self.sign_in("a@example.com", name="MacBook", kind="mac")
        status, error = self.call("PUT", "/v1/device", {"kind": "iphone"}, token=mac["token"])
        self.assertEqual((status, error["error"]), (400, "bad_device"))
        phone = self.sign_in("b@example.com", name="iPhone", kind="iphone")
        status, error = self.call("PUT", "/v1/device", {"kind": "mac-host"}, token=phone["token"])
        self.assertEqual((status, error["error"]), (400, "bad_device"))

    def test_an_account_holds_a_limited_number_of_devices(self):
        for seed in range(accounts.DEVICES_PER_ACCOUNT):
            self.sign_in(seed=seed + 1, name=f"Device {seed}")
            self.now += 120
        self.now += 3600  # Past the hourly limit on codes for one address.
        self.call("POST", "/v1/auth/start", {"email": "selamet@example.com"})
        status, body = self.call(
            "POST",
            "/v1/auth/verify",
            {"email": "selamet@example.com", "code": self.outbox.code("selamet@example.com"), "device": device(seed=200)},
        )
        self.assertEqual((status, body["error"]), (409, "too_many_devices"))

    # Leaving

    def test_signing_out_takes_the_device_off_the_account(self):
        phone = self.sign_in()
        self.now += 120
        mac = self.sign_in(name="Mac mini", kind="mac-host", seed=2)
        status, _ = self.call("POST", "/v1/auth/signout", token=phone["token"])
        self.assertEqual(status, 200)
        status, _ = self.call("GET", "/v1/me", token=phone["token"])
        self.assertEqual(status, 401)
        _, me = self.call("GET", "/v1/me", token=mac["token"])
        self.assertEqual([d["name"] for d in me["devices"]], ["Mac mini"])

    def test_one_device_can_remove_another(self):
        phone = self.sign_in()
        self.now += 120
        mac = self.sign_in(name="Mac mini", kind="mac-host", seed=2)
        status, _ = self.call("DELETE", f"/v1/devices/{phone['device_id']}", token=mac["token"])
        self.assertEqual(status, 200)
        status, _ = self.call("GET", "/v1/me", token=phone["token"])
        self.assertEqual(status, 401)

    def test_a_device_of_another_account_cannot_be_removed(self):
        mine = self.sign_in("a@example.com")
        theirs = self.sign_in("b@example.com", seed=2)
        status, _ = self.call("DELETE", f"/v1/devices/{theirs['device_id']}", token=mine["token"])
        self.assertEqual(status, 404)
        status, _ = self.call("GET", "/v1/me", token=theirs["token"])
        self.assertEqual(status, 200)

    def test_deleting_the_account_removes_everything_about_it(self):
        phone = self.sign_in()
        self.now += 120
        mac = self.sign_in(name="Mac mini", kind="mac-host", seed=2)
        status, _ = self.call("DELETE", "/v1/me", token=phone["token"])
        self.assertEqual(status, 200)
        for token in (phone["token"], mac["token"]):
            status, _ = self.call("GET", "/v1/me", token=token)
            self.assertEqual(status, 401)
        dump = self.dump()
        self.assertNotIn("selamet@example.com", dump)
        self.assertNotIn("Mac mini", dump)

    # Asking to connect

    def blob(self, size, seed=5):
        return base64.b64encode(bytes([seed]) * size).decode()

    def ask(self, token, **target):
        return self.call("POST", "/v1/requests", {**target, "key": self.blob(32), "signature": self.blob(64)}, token=token)

    def two_people(self):
        guest = self.sign_in("guest@example.com", name="Guest iPhone", seed=1)
        owner = self.sign_in("owner@example.com", name="Owner Mac", kind="mac-host", seed=2)
        return guest, owner

    def test_a_request_by_email_reaches_the_other_persons_mac(self):
        guest, owner = self.two_people()
        status, asked = self.ask(guest["token"], email=" Owner@Example.com")
        self.assertEqual(status, 200, asked)
        status, body = self.call("GET", "/v1/requests/incoming?wait=0", token=owner["token"])
        self.assertEqual(status, 200)
        (request,) = body["requests"]
        self.assertEqual(request["id"], asked["id"])
        self.assertEqual(request["email"], "guest@example.com")
        self.assertEqual(request["device_name"], "Guest iPhone")
        self.assertEqual(request["device_key"], key(1))
        self.assertEqual((request["key"], request["signature"]), (self.blob(32), self.blob(64)))
        self.assertFalse(request["own"])

    def test_the_answer_comes_back_sealed_as_the_mac_sent_it(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        status, body = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=guest["token"])
        self.assertEqual((status, body["state"]), (200, "pending"))
        sealed = self.blob(200, seed=9)
        status, _ = self.call("POST", f"/v1/requests/{asked['id']}/answer", {"accept": True, "sealed": sealed}, token=owner["token"])
        self.assertEqual(status, 200)
        _, body = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=guest["token"])
        self.assertEqual((body["state"], body["sealed"], body["device_name"]), ("accepted", sealed, "Owner Mac"))
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=owner["token"])
        self.assertEqual(incoming["requests"], [])

    def test_a_refusal_comes_back_without_anything_sealed(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        self.call("POST", f"/v1/requests/{asked['id']}/answer", {"accept": False}, token=owner["token"])
        _, body = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=guest["token"])
        self.assertEqual(body["state"], "denied")
        self.assertNotIn("sealed", body)

    def test_a_request_is_answered_once(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        self.call("POST", f"/v1/requests/{asked['id']}/answer", {"accept": False}, token=owner["token"])
        status, body = self.call(
            "POST", f"/v1/requests/{asked['id']}/answer", {"accept": True, "sealed": self.blob(10)}, token=owner["token"]
        )
        self.assertEqual((status, body["error"]), (409, "answered"))

    def test_accepting_needs_something_sealed_and_not_too_much_of_it(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        for sealed in (None, "not base64!", self.blob(accounts.SEALED_LIMIT + 1)):
            body = {"accept": True} if sealed is None else {"accept": True, "sealed": sealed}
            status, error = self.call("POST", f"/v1/requests/{asked['id']}/answer", body, token=owner["token"])
            self.assertEqual((status, error["error"]), (400, "bad_request"))

    def test_a_request_goes_unanswered_after_two_minutes(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        self.now += 121
        _, body = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=guest["token"])
        self.assertEqual(body["state"], "expired")
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=owner["token"])
        self.assertEqual(incoming["requests"], [])
        status, _ = self.call(
            "POST", f"/v1/requests/{asked['id']}/answer", {"accept": True, "sealed": self.blob(10)}, token=owner["token"]
        )
        self.assertEqual(status, 404)

    def test_an_address_nobody_uses_looks_the_same_as_one_somebody_does(self):
        guest, _ = self.two_people()
        status, asked = self.ask(guest["token"], email="nobody@example.com")
        self.assertEqual(status, 200)
        _, body = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=guest["token"])
        self.assertEqual(body["state"], "pending")

    def test_only_the_asker_can_read_the_answer(self):
        guest, owner = self.two_people()
        other = self.sign_in("other@example.com", seed=3)
        _, asked = self.ask(guest["token"], email="owner@example.com")
        for token in (other["token"], owner["token"]):
            status, _ = self.call("GET", f"/v1/requests/{asked['id']}?wait=0", token=token)
            self.assertEqual(status, 404)

    def test_only_a_mac_of_the_person_asked_can_answer(self):
        guest, owner = self.two_people()
        other = self.sign_in("other@example.com", name="Other Mac", kind="mac-host", seed=3)
        self.now += 120
        owners_phone = self.sign_in("owner@example.com", name="Owner iPhone", seed=4)
        _, asked = self.ask(guest["token"], email="owner@example.com")
        for token in (other["token"], guest["token"], owners_phone["token"]):
            status, _ = self.call(
                "POST", f"/v1/requests/{asked['id']}/answer", {"accept": True, "sealed": self.blob(10)}, token=token
            )
            self.assertEqual(status, 404)
        for token in (other["token"], owners_phone["token"]):
            _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=token)
            self.assertEqual(incoming["requests"], [])

    def test_a_device_reaches_its_own_mac_by_naming_it(self):
        phone = self.sign_in(name="My iPhone", seed=1)
        self.now += 120
        mac = self.sign_in(name="Mac mini", kind="mac-host", seed=2)
        self.now += 120
        second = self.sign_in(name="MacBook", kind="mac-host", seed=3)
        status, asked = self.ask(phone["token"], device=mac["device_id"])
        self.assertEqual(status, 200)
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=mac["token"])
        self.assertEqual([r["id"] for r in incoming["requests"]], [asked["id"]])
        self.assertTrue(incoming["requests"][0]["own"])
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=second["token"])
        self.assertEqual(incoming["requests"], [])
        status, _ = self.call(
            "POST", f"/v1/requests/{asked['id']}/answer", {"accept": True, "sealed": self.blob(10)}, token=second["token"]
        )
        self.assertEqual(status, 404)

    def test_a_device_cannot_name_somebody_elses_mac_or_a_device_that_is_not_a_mac(self):
        guest, owner = self.two_people()
        self.now += 120
        guests_ipad = self.sign_in("guest@example.com", name="Guest iPad", kind="ipad", seed=5)
        for device in (owner["device_id"], guests_ipad["device_id"], "nope"):
            status, body = self.ask(guest["token"], device=device)
            self.assertEqual((status, body["error"]), (404, "not_found"))

    def test_a_request_must_say_who_it_is_for_and_carry_a_key_and_a_signature(self):
        guest, owner = self.two_people()
        good = {"email": "owner@example.com", "key": self.blob(32), "signature": self.blob(64)}
        bads = [
            {**good, "key": self.blob(31)},
            {**good, "signature": "x"},
            {"key": good["key"], "signature": good["signature"]},
            {**good, "device": owner["device_id"]},
        ]
        for bad in bads:
            status, body = self.call("POST", "/v1/requests", bad, token=guest["token"])
            self.assertEqual((status, body["error"]), (400, "bad_request"), bad)
        status, body = self.call("POST", "/v1/requests", {**good, "email": "nope"}, token=guest["token"])
        self.assertEqual((status, body["error"]), (400, "bad_email"))

    def test_asking_again_replaces_the_earlier_request(self):
        guest, owner = self.two_people()
        _, first = self.ask(guest["token"], email="owner@example.com")
        _, second = self.ask(guest["token"], email="owner@example.com")
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=owner["token"])
        self.assertEqual([r["id"] for r in incoming["requests"]], [second["id"]])
        status, _ = self.call("GET", f"/v1/requests/{first['id']}?wait=0", token=guest["token"])
        self.assertEqual(status, 404)

    def test_one_person_cannot_keep_asking_another(self):
        guest, owner = self.two_people()
        for _ in range(accounts.REQUESTS_PER_PERSON_PER_HOUR):
            status, _ = self.ask(guest["token"], email="owner@example.com")
            self.assertEqual(status, 200)
        status, body = self.ask(guest["token"], email="owner@example.com")
        self.assertEqual((status, body["error"]), (429, "too_many"))
        self.now += 3601
        status, _ = self.ask(guest["token"], email="owner@example.com")
        self.assertEqual(status, 200)

    def test_requests_to_your_own_mac_are_not_counted_against_you(self):
        phone = self.sign_in(name="My iPhone", seed=1)
        self.now += 120
        mac = self.sign_in(name="Mac mini", kind="mac-host", seed=2)
        for _ in range(accounts.REQUESTS_PER_PERSON_PER_HOUR + 3):
            status, _ = self.ask(phone["token"], device=mac["device_id"])
            self.assertEqual(status, 200)

    def test_a_waiting_mac_hears_of_a_request_as_soon_as_it_is_made(self):
        import threading
        import time as real

        guest, owner = self.two_people()
        heard = {}

        def wait():
            started = real.monotonic()
            _, heard["body"] = self.call("GET", "/v1/requests/incoming?wait=5", token=owner["token"])
            heard["took"] = real.monotonic() - started

        thread = threading.Thread(target=wait)
        thread.start()
        real.sleep(0.3)
        self.ask(guest["token"], email="owner@example.com")
        thread.join(6)
        self.assertEqual(len(heard["body"]["requests"]), 1)
        self.assertLess(heard["took"], 3)

    def test_a_waiting_asker_hears_the_answer_as_soon_as_it_is_given(self):
        import threading
        import time as real

        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        heard = {}

        def wait():
            started = real.monotonic()
            _, heard["body"] = self.call("GET", f"/v1/requests/{asked['id']}?wait=5", token=guest["token"])
            heard["took"] = real.monotonic() - started

        thread = threading.Thread(target=wait)
        thread.start()
        real.sleep(0.3)
        self.call("POST", f"/v1/requests/{asked['id']}/answer", {"accept": False}, token=owner["token"])
        thread.join(6)
        self.assertEqual(heard["body"]["state"], "denied")
        self.assertLess(heard["took"], 3)

    def test_waiting_gives_up_quietly_when_nothing_happens(self):
        _, owner = self.two_people()
        status, body = self.call("GET", "/v1/requests/incoming?wait=1", token=owner["token"])
        self.assertEqual((status, body["requests"]), (200, []))

    def test_requests_go_with_the_account_that_made_them(self):
        guest, owner = self.two_people()
        _, asked = self.ask(guest["token"], email="owner@example.com")
        self.call("DELETE", "/v1/me", token=guest["token"])
        _, incoming = self.call("GET", "/v1/requests/incoming?wait=0", token=owner["token"])
        self.assertEqual(incoming["requests"], [])

    def test_nothing_about_a_request_is_written_to_disk(self):
        guest, owner = self.two_people()
        self.ask(guest["token"], email="owner@example.com")
        dump = self.dump()
        self.assertNotIn(self.blob(32), dump)

    # The edges of the service

    def test_nothing_is_answered_without_a_valid_token(self):
        for token in (None, "nope"):
            for method, path in [("GET", "/v1/me"), ("DELETE", "/v1/me"), ("PUT", "/v1/device"), ("POST", "/v1/auth/signout")]:
                status, body = self.call(method, path, {} if method == "PUT" else None, token=token)
                self.assertEqual((status, body["error"]), (401, "signed_out"), (method, path))

    def test_bad_requests_are_turned_away(self):
        status, body = self.call("POST", "/v1/auth/start", raw=b"{not json")
        self.assertEqual((status, body["error"]), (400, "bad_request"))
        status, body = self.call("POST", "/v1/auth/start", raw=b"[1, 2]")
        self.assertEqual((status, body["error"]), (400, "bad_request"))
        status, body = self.call("POST", "/v1/auth/start", raw=b'{"email": "' + b"a" * 70_000 + b'"}')
        self.assertEqual((status, body["error"]), (413, "too_large"))
        status, body = self.call("GET", "/v1/nowhere")
        self.assertEqual((status, body["error"]), (404, "not_found"))

    def test_health_answers_without_a_token(self):
        self.assertEqual(self.call("GET", "/health"), (200, {"ok": True}))


if __name__ == "__main__":
    unittest.main()
