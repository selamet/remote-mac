"""Tests for the account service, run over real HTTP on localhost: cd accounts && python3 -m unittest test_accounts"""
import base64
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

    def send_code(self, email, code):
        self.sent.append((email, code))

    def code(self, email):
        return [c for e, c in self.sent if e == email.strip().lower()][-1]


def key(seed):
    return base64.b64encode(bytes([seed]) * 32).decode()


def device(name="Selamet iPhone", kind="iphone", seed=1):
    return {"name": name, "kind": kind, "key": key(seed)}


class MailTests(unittest.TestCase):
    def test_the_mail_carries_the_code_as_text_and_in_the_apps_look(self):
        message = accounts.code_message("Remote Mac <remotemac@selamet.dev>", "a@example.com", "048213")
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
        message = accounts.code_message("x@selamet.dev", "a@example.com", "123456")
        for text in (message["subject"], message["text"], message["html"]):
            self.assertFalse(any(ord(c) >= 0x1F000 or 0x2600 <= ord(c) <= 0x27BF for c in text))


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

    def call(self, method, path, body=None, token=None, raw=None, address=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        headers = {}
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

    def test_a_code_that_could_not_be_mailed_is_not_held_against_the_person(self):
        def fail(email, code):
            raise OSError("mail service said no")

        self.outbox.send_code = fail
        status, body = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual((status, body["error"]), (502, "mail_failed"))
        del self.outbox.send_code
        status, _ = self.call("POST", "/v1/auth/start", {"email": "a@example.com"})
        self.assertEqual(status, 200)
        self.assertEqual(len(self.outbox.sent), 1)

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
        status, _ = self.call("PUT", "/v1/device", {"name": "Evdeki Mac", "relay_id": relay_id}, token=body["token"])
        self.assertEqual(status, 200)
        _, me = self.call("GET", "/v1/me", token=body["token"])
        self.assertEqual((me["devices"][0]["name"], me["devices"][0]["relay_id"]), ("Evdeki Mac", relay_id))
        status, error = self.call("PUT", "/v1/device", {"relay_id": "nope"}, token=body["token"])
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
