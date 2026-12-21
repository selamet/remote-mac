"""Optional accounts for Remote Mac.

An account is an email address and the devices signed in to it. The service only
introduces devices to each other: it never holds a key that opens a session, and
a Mac still asks its owner before letting a new device in.

Signing in: POST /v1/auth/start {email} mails a six-digit code; POST /v1/auth/verify
{email, code, device} trades it for a token. Every other call carries the token as
"Authorization: Bearer <token>". One token belongs to one device; signing out takes
the device off the account.

Meant to listen on localhost behind a TLS proxy, which is why the caller's address
is read from X-Forwarded-For.
"""
import base64
import binascii
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CODE_LIFETIME = 600
CODE_GUESSES = 5
CODE_INTERVAL = 60
CODES_PER_ADDRESS_PER_HOUR = 20
DEVICES_PER_ACCOUNT = 20
NAME_LIMIT = 60
BODY_LIMIT = 16 * 1024
KINDS = {"mac-host", "mac", "iphone", "ipad"}
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY,
    email TEXT NOT NULL UNIQUE,
    created REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS codes (
    email TEXT PRIMARY KEY,
    digest TEXT NOT NULL,
    sent REAL NOT NULL,
    guesses INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY,
    account INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    kind TEXT NOT NULL,
    key TEXT NOT NULL,
    relay_id TEXT,
    token TEXT NOT NULL UNIQUE,
    seen REAL NOT NULL,
    UNIQUE (account, key)
);
"""


class Refusal(Exception):
    def __init__(self, status, error, **extra):
        super().__init__(error)
        self.status, self.body = status, {"error": error, **extra}


class LogMailer:
    """Writes the code to the log instead of mailing it. For development only."""

    def send_code(self, email, code):
        print(f"code for {email}: {code}", flush=True)


class ResendMailer:
    def __init__(self, api_key, sender):
        self.api_key, self.sender = api_key, sender

    def send_code(self, email, code):
        body = {
            "from": self.sender,
            "to": [email],
            "subject": f"Remote Mac giriş kodun: {code}",
            "text": (
                f"Remote Mac giriş kodun: {code}\n\n"
                "Kod 10 dakika geçerli. Bu isteği sen yapmadıysan bu e-postayı yok sayabilirsin."
            ),
        }
        request = urllib.request.Request(
            "https://api.resend.com/emails",
            data=json.dumps(body).encode(),
            headers={"Authorization": f"Bearer {self.api_key}", "Content-Type": "application/json"},
        )
        urllib.request.urlopen(request, timeout=10).close()


def _digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def _blob(text, length):
    """Whether text is base64 for exactly `length` bytes."""
    if not isinstance(text, str):
        return False
    try:
        return len(base64.b64decode(text, validate=True)) == length
    except (binascii.Error, ValueError):
        return False


class Accounts:
    def __init__(self, path, mailer, clock=time.time):
        self.mailer, self.clock = mailer, clock
        self.lock = threading.Lock()
        # Codes live ten minutes, so a secret that changes with each start is enough.
        self.secret = secrets.token_bytes(32)
        self.asked = {}
        self.db = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self.db.execute("PRAGMA foreign_keys = ON")
        self.db.execute("PRAGMA secure_delete = ON")
        self.db.executescript(SCHEMA)

    def close(self):
        with self.lock:
            self.db.close()

    # Signing in

    def start(self, email, address):
        email = self._email(email)
        now = self.clock()
        with self.lock:
            recent = [at for at in self.asked.get(address, []) if now - at < 3600]
            if len(recent) >= CODES_PER_ADDRESS_PER_HOUR:
                raise Refusal(429, "too_many")
            row = self.db.execute("SELECT sent FROM codes WHERE email = ?", (email,)).fetchone()
            if row and now - row[0] < CODE_INTERVAL:
                raise Refusal(429, "too_soon", retry_after=int(CODE_INTERVAL - (now - row[0])) + 1)
            code = f"{secrets.randbelow(1_000_000):06d}"
            self.db.execute(
                "INSERT OR REPLACE INTO codes (email, digest, sent, guesses) VALUES (?, ?, ?, 0)",
                (email, self._code_digest(email, code), now),
            )
            if len(self.asked) > 10_000:
                self.asked = {who: times for who, times in self.asked.items() if now - times[-1] < 3600}
            self.asked[address] = recent + [now]
        self.mailer.send_code(email, code)

    def verify(self, email, code, device):
        email = self._email(email)
        name, kind, key = self._device(device)
        now = self.clock()
        with self.lock:
            row = self.db.execute("SELECT digest, sent, guesses FROM codes WHERE email = ?", (email,)).fetchone()
            good = (
                row is not None
                and now - row[1] <= CODE_LIFETIME
                and row[2] < CODE_GUESSES
                and isinstance(code, str)
                and hmac.compare_digest(row[0], self._code_digest(email, code))
            )
            if not good:
                self.db.execute("UPDATE codes SET guesses = guesses + 1 WHERE email = ?", (email,))
                raise Refusal(401, "wrong_code")
            self.db.execute("BEGIN")
            try:
                self.db.execute("INSERT OR IGNORE INTO accounts (email, created) VALUES (?, ?)", (email, now))
                account = self.db.execute("SELECT id FROM accounts WHERE email = ?", (email,)).fetchone()[0]
                self.db.execute("DELETE FROM devices WHERE account = ? AND key = ?", (account, key))
                count = self.db.execute("SELECT COUNT(*) FROM devices WHERE account = ?", (account,)).fetchone()[0]
                if count >= DEVICES_PER_ACCOUNT:
                    raise Refusal(409, "too_many_devices")
                token, identifier = secrets.token_urlsafe(32), secrets.token_urlsafe(12)
                self.db.execute(
                    "INSERT INTO devices (id, account, name, kind, key, token, seen) VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (identifier, account, name, kind, key, _digest(token), now),
                )
                self.db.execute("DELETE FROM codes WHERE email = ?", (email,))
                self.db.execute("COMMIT")
            except BaseException:
                self.db.execute("ROLLBACK")
                raise
        return {"token": token, "email": email, "device_id": identifier}

    # With a token

    def me(self, token):
        with self.lock:
            account, current = self._signed_in(token)
            email = self.db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
            rows = self.db.execute(
                "SELECT id, name, kind, key, relay_id, seen FROM devices WHERE account = ? ORDER BY name, id", (account,)
            ).fetchall()
        devices = [
            {"id": r[0], "name": r[1], "kind": r[2], "key": r[3], "relay_id": r[4], "seen": r[5], "current": r[0] == current}
            for r in rows
        ]
        return {"email": email, "devices": devices}

    def update_device(self, token, changes):
        if not isinstance(changes, dict):
            raise Refusal(400, "bad_device")
        name, relay_id = changes.get("name"), changes.get("relay_id")
        if name is not None and not self._name(name):
            raise Refusal(400, "bad_device")
        if relay_id is not None and not _blob(relay_id, 16):
            raise Refusal(400, "bad_device")
        with self.lock:
            _, current = self._signed_in(token)
            if name is not None:
                self.db.execute("UPDATE devices SET name = ? WHERE id = ?", (name.strip(), current))
            if relay_id is not None:
                self.db.execute("UPDATE devices SET relay_id = ? WHERE id = ?", (relay_id, current))

    def sign_out(self, token):
        with self.lock:
            _, current = self._signed_in(token)
            self.db.execute("DELETE FROM devices WHERE id = ?", (current,))

    def remove_device(self, token, identifier):
        with self.lock:
            account, _ = self._signed_in(token)
            removed = self.db.execute("DELETE FROM devices WHERE id = ? AND account = ?", (identifier, account)).rowcount
        if not removed:
            raise Refusal(404, "not_found")

    def delete_account(self, token):
        with self.lock:
            account, _ = self._signed_in(token)
            email = self.db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
            self.db.execute("DELETE FROM codes WHERE email = ?", (email,))
            self.db.execute("DELETE FROM accounts WHERE id = ?", (account,))

    # Pieces

    def _signed_in(self, token):
        """The account and device a token belongs to. Call with the lock held."""
        row = None
        if token:
            row = self.db.execute("SELECT account, id FROM devices WHERE token = ?", (_digest(token),)).fetchone()
        if row is None:
            raise Refusal(401, "signed_out")
        self.db.execute("UPDATE devices SET seen = ? WHERE id = ?", (self.clock(), row[1]))
        return row

    def _code_digest(self, email, code):
        return hmac.new(self.secret, f"{email}:{code}".encode(), hashlib.sha256).hexdigest()

    @staticmethod
    def _email(email):
        if not isinstance(email, str):
            raise Refusal(400, "bad_email")
        email = email.strip().lower()
        if len(email) > 254 or not EMAIL.match(email):
            raise Refusal(400, "bad_email")
        return email

    @staticmethod
    def _name(name):
        return isinstance(name, str) and 0 < len(name.strip()) <= NAME_LIMIT

    def _device(self, device):
        if not isinstance(device, dict):
            raise Refusal(400, "bad_device")
        name, kind, key = device.get("name"), device.get("kind"), device.get("key")
        if not self._name(name) or kind not in KINDS or not _blob(key, 32):
            raise Refusal(400, "bad_device")
        return name.strip(), kind, key


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    accounts = None

    def log_message(self, *args):
        pass

    def do_GET(self):
        self._answer("GET")

    def do_POST(self):
        self._answer("POST")

    def do_PUT(self):
        self._answer("PUT")

    def do_DELETE(self):
        self._answer("DELETE")

    def _answer(self, method):
        try:
            status, body = 200, self._route(method, self.path.split("?")[0]) or {}
        except Refusal as refusal:
            status, body = refusal.status, refusal.body
        except Exception as error:  # A fault of ours must not take the connection down with it.
            print(f"error: {method} {self.path}: {error!r}", flush=True)
            status, body = 500, {"error": "server"}
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if status == 413:
            # The body was left unread, so the connection cannot be used again.
            self.send_header("Connection", "close")
            self.close_connection = True
        self.end_headers()
        self.wfile.write(data)

    def _route(self, method, path):
        service = self.accounts
        if (method, path) == ("GET", "/health"):
            return {"ok": True}
        if (method, path) == ("POST", "/v1/auth/start"):
            return service.start(self._body().get("email"), self._address())
        if (method, path) == ("POST", "/v1/auth/verify"):
            body = self._body()
            return service.verify(body.get("email"), body.get("code"), body.get("device"))
        if (method, path) == ("POST", "/v1/auth/signout"):
            return service.sign_out(self._token())
        if (method, path) == ("GET", "/v1/me"):
            return service.me(self._token())
        if (method, path) == ("DELETE", "/v1/me"):
            return service.delete_account(self._token())
        if (method, path) == ("PUT", "/v1/device"):
            token = self._token()
            service.me(token)  # Refuse a missing token before complaining about the body.
            return service.update_device(token, self._body())
        if method == "DELETE" and path.startswith("/v1/devices/"):
            return service.remove_device(self._token(), path[len("/v1/devices/"):])
        raise Refusal(404, "not_found")

    def _token(self):
        header = self.headers.get("Authorization", "")
        return header[7:] if header.startswith("Bearer ") else None

    def _address(self):
        # The proxy in front appends the caller's address; anything before it came from the caller.
        forwarded = self.headers.get("X-Forwarded-For", "")
        return forwarded.split(",")[-1].strip() or self.client_address[0]

    def _body(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            raise Refusal(400, "bad_request")
        if length > BODY_LIMIT:
            raise Refusal(413, "too_large")
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            raise Refusal(400, "bad_request")
        if not isinstance(body, dict):
            raise Refusal(400, "bad_request")
        return body


def serve(accounts, host, port):
    """Start answering on a background thread; returns the server."""
    handler = type("BoundHandler", (Handler,), {"accounts": accounts})
    server = ThreadingHTTPServer((host, port), handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def main():
    key = os.environ.get("RESEND_API_KEY")
    sender = os.environ.get("MAIL_FROM", "Remote Mac <giris@remotemac.selamet.dev>")
    mailer = ResendMailer(key, sender) if key else LogMailer()
    accounts = Accounts(os.environ.get("ACCOUNTS_DB", "accounts.db"), mailer)
    port = int(os.environ.get("PORT", "47820"))
    serve(accounts, os.environ.get("BIND", "0.0.0.0"), port)
    print(f"accounts listening on {port}, mail via {type(mailer).__name__}", flush=True)
    threading.Event().wait()


if __name__ == "__main__":
    main()
