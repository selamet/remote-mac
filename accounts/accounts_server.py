"""Optional accounts for Remote Mac.

An account is an email address and the devices signed in to it. The service only
introduces devices to each other: it never holds a key that opens a session, and
a Mac still asks its owner before letting a new device in.

Signing in: POST /v1/auth/start {email, language?} mails a six-digit code, in the
language picked in the app, else the request's Accept-Language, else English;
POST /v1/auth/verify {email, code, device} trades it for a token. Every other call carries the token as
"Authorization: Bearer <token>". One token belongs to one device; signing out takes
the device off the account.

Signing in with Apple: POST /v1/auth/apple {identity_token, device} takes the token Apple
gave the app. It must be signed by Apple, made for this app, and carry the SHA-256 of the
device's key as its nonce, so a token is good for the one device it was made for.

Asking to connect: POST /v1/requests names a person by email, or one of the caller's own
Macs, and carries a one-time public key. The Mac asked sees it at GET /v1/requests/incoming
and answers with POST /v1/requests/<id>/answer; what it sends back is sealed to that key, so
the service passes it on without being able to read it. Requests live two minutes, in memory.

Meant to listen on localhost behind a TLS proxy, which is why the caller's address
is read from X-Forwarded-For.
"""
import base64
import binascii
import hashlib
import hmac
import html
import json
import os
import re
import secrets
import sqlite3
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CODE_LIFETIME = 600
CODE_GUESSES = 5
CODE_INTERVAL = 60
CODES_PER_ADDRESS_PER_HOUR = 20
DEVICES_PER_ACCOUNT = 20
NAME_LIMIT = 60
BODY_LIMIT = 16 * 1024
DISCARD_LIMIT = 1024 * 1024
REQUEST_LIFETIME = 120
REQUESTS_PER_PERSON_PER_HOUR = 6
SEALED_LIMIT = 2048
WAIT_LIMIT = 25
KINDS = {"mac-host", "mac", "iphone", "ipad"}
MAC_KINDS = {"mac-host", "mac"}
EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
    id INTEGER PRIMARY KEY,
    email TEXT NOT NULL UNIQUE,
    created REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS apple_people (
    sub TEXT PRIMARY KEY,
    account INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE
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

    def send_code(self, email, code, language="en"):
        print(f"code for {email} ({language}): {code}", flush=True)


MAIL_HTML = """<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light only">
<title>{html_title}</title>
</head>
<body style="margin:0;padding:0;background-color:#FDDDD7;">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;">{preheader}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#F4FBCF;background-image:linear-gradient(160deg,#C7E5BB 0%,#F4FBCF 45%,#FBF3EC 75%,#FDDDD7 100%);">
<tr><td align="center" style="padding:40px 16px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:440px;">
<tr><td align="center" style="padding:0 0 22px 0;">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
<td style="padding:0 10px 0 0;vertical-align:middle;">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="38" height="24" align="center" valign="middle" style="width:38px;height:24px;border:2px solid #111111;border-radius:14px;">
<div style="width:14px;height:6px;border-radius:3px;background-color:#399E8E;font-size:0;line-height:0;">&nbsp;</div>
</td></tr></table>
</td>
<td style="vertical-align:middle;font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:17px;font-weight:700;letter-spacing:-0.3px;color:#111111;">Remote Mac</td>
</tr></table>
</td></tr>
<tr><td style="background-color:#FFFFFF;border-radius:32px;padding:36px 30px 32px 30px;box-shadow:0 18px 40px rgba(17,17,17,0.08);" align="center">
<div style="font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:11px;font-weight:600;letter-spacing:1.6px;text-transform:uppercase;color:#565B50;">{eyebrow}</div>
<div style="font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:28px;line-height:34px;letter-spacing:-0.8px;color:#111111;padding:10px 0 22px 0;"><span style="font-weight:300;">{title_light}</span><span style="font-weight:700;">{title_bold}</span></div>
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
<td style="background-color:#F3F4EE;border-radius:22px;padding:16px 26px;font-family:'SF Mono',SFMono-Regular,Menlo,Consolas,monospace;font-size:34px;line-height:40px;font-weight:600;letter-spacing:8px;color:#111111;">{code}</td>
</tr></table>
<div style="font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:14px;line-height:21px;color:#565B50;padding:22px 6px 0 6px;">{body}</div>
<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin-top:20px;"><tr>
<td style="background-color:#F7FA9E;border-radius:16px;padding:8px 14px;font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:12px;line-height:17px;font-weight:600;color:#111111;">{warning}</td>
</tr></table>
</td></tr>
<tr><td align="center" style="padding:22px 24px 0 24px;font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:12px;line-height:18px;color:#565B50;">{ignore}</td></tr>
<tr><td align="center" style="padding:20px 24px 8px 24px;font-family:Urbanist,-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:13px;line-height:22px;color:#565B50;">by&nbsp;<a href="https://selamet.dev" title="selamet.dev" style="text-decoration:none;font-family:'New York',Georgia,'Times New Roman',serif;font-size:18px;color:#111111;"><span style="font-weight:300;color:#B4B4B4;">/</span><span>s</span><span style="font-weight:300;color:#399E8E;">.{9}</span><span>v</span><span style="font-weight:300;color:#B4B4B4;">/</span></a></td></tr>
</table>
</td></tr>
</table>
</body>
</html>
"""


# The sign-in mail in every language the apps speak. Each line is plain text; the markup escapes it.
MAIL_TEXTS = {
    "en": {
        "subject": "Your Remote Mac sign-in code: {code}",
        "html_title": "Your Remote Mac sign-in code",
        "preheader": "Your sign-in code: {code}. Valid for 10 minutes.",
        "eyebrow": "Sign-in code",
        "title_light": "Sign in to ",
        "title_bold": "your account",
        "body": "Enter this code on the Remote Mac sign-in screen. It is valid for 10 minutes and works once.",
        "warning": "Don't share this code with anyone; we will never ask for it.",
        "ignore": "If you didn't ask for this, you can ignore this email; no one can get into your account without the code.",
    },
    "tr": {
        "subject": "Remote Mac giriş kodun: {code}",
        "html_title": "Remote Mac giriş kodun",
        "preheader": "Giriş kodun: {code}. 10 dakika geçerli.",
        "eyebrow": "Giriş kodu",
        "title_light": "Hesabına ",
        "title_bold": "giriş yap",
        "body": "Bu kodu Remote Mac'teki giriş ekranına yaz. Kod 10 dakika geçerli ve bir kez kullanılır.",
        "warning": "Kodu kimseyle paylaşma; biz de sormayız.",
        "ignore": "Bu isteği sen yapmadıysan bu e-postayı yok sayabilirsin; kod olmadan kimse hesabına giremez.",
    },
    "de": {
        "subject": "Dein Anmeldecode für Remote Mac: {code}",
        "html_title": "Dein Anmeldecode für Remote Mac",
        "preheader": "Dein Anmeldecode: {code}. 10 Minuten gültig.",
        "eyebrow": "Anmeldecode",
        "title_light": "Bei deinem Konto ",
        "title_bold": "anmelden",
        "body": "Gib diesen Code im Anmeldebildschirm von Remote Mac ein. Er ist 10 Minuten gültig und nur einmal verwendbar.",
        "warning": "Teile den Code mit niemandem; wir fragen nie danach.",
        "ignore": "Wenn du das nicht angefordert hast, kannst du diese E-Mail ignorieren; ohne den Code kommt niemand in dein Konto.",
    },
    "es": {
        "subject": "Tu código de acceso a Remote Mac: {code}",
        "html_title": "Tu código de acceso a Remote Mac",
        "preheader": "Tu código de acceso: {code}. Válido durante 10 minutos.",
        "eyebrow": "Código de acceso",
        "title_light": "Inicia sesión ",
        "title_bold": "en tu cuenta",
        "body": "Introduce este código en la pantalla de inicio de sesión de Remote Mac. Es válido durante 10 minutos y solo se puede usar una vez.",
        "warning": "No compartas este código con nadie; nunca te lo pediremos.",
        "ignore": "Si no lo has solicitado, puedes ignorar este correo; nadie puede entrar en tu cuenta sin el código.",
    },
    "fr": {
        "subject": "Ton code de connexion Remote Mac\u00a0: {code}",
        "html_title": "Ton code de connexion Remote Mac",
        "preheader": "Ton code de connexion\u00a0: {code}. Valable 10 minutes.",
        "eyebrow": "Code de connexion",
        "title_light": "Connecte-toi ",
        "title_bold": "à ton compte",
        "body": "Saisis ce code sur l’écran de connexion de Remote Mac. Il est valable 10 minutes et ne sert qu’une fois.",
        "warning": "Ne partage ce code avec personne\u00a0; nous ne te le demanderons jamais.",
        "ignore": "Si tu n’as rien demandé, ignore cet e-mail\u00a0; personne ne peut accéder à ton compte sans le code.",
    },
    "it": {
        "subject": "Il tuo codice di accesso a Remote Mac: {code}",
        "html_title": "Il tuo codice di accesso a Remote Mac",
        "preheader": "Il tuo codice di accesso: {code}. Valido per 10 minuti.",
        "eyebrow": "Codice di accesso",
        "title_light": "Accedi ",
        "title_bold": "al tuo account",
        "body": "Inserisci questo codice nella schermata di accesso di Remote Mac. È valido per 10 minuti e si può usare una sola volta.",
        "warning": "Non condividere il codice con nessuno; non te lo chiederemo mai.",
        "ignore": "Se non l'hai richiesto tu, puoi ignorare questa email; senza il codice nessuno può entrare nel tuo account.",
    },
    "pt-BR": {
        "subject": "Seu código de acesso ao Remote Mac: {code}",
        "html_title": "Seu código de acesso ao Remote Mac",
        "preheader": "Seu código de acesso: {code}. Válido por 10 minutos.",
        "eyebrow": "Código de acesso",
        "title_light": "Entre ",
        "title_bold": "na sua conta",
        "body": "Digite este código na tela de entrada do Remote Mac. Ele vale por 10 minutos e só pode ser usado uma vez.",
        "warning": "Não compartilhe este código com ninguém; nós nunca vamos pedi-lo.",
        "ignore": "Se não foi você que pediu, ignore este e-mail; ninguém entra na sua conta sem o código.",
    },
    "ru": {
        "subject": "Твой код для входа в Remote Mac: {code}",
        "html_title": "Твой код для входа в Remote Mac",
        "preheader": "Код для входа: {code}. Действует 10 минут.",
        "eyebrow": "Код для входа",
        "title_light": "Войди ",
        "title_bold": "в учётную запись",
        "body": "Введи этот код на экране входа в Remote Mac. Он действует 10 минут и подходит только один раз.",
        "warning": "Никому не сообщай этот код; мы никогда его не спрашиваем.",
        "ignore": "Если ты не запрашивал код, просто не обращай внимания на это письмо: без кода никто не войдёт в твою учётную запись.",
    },
    "ja": {
        "subject": "Remote Mac のサインインコード: {code}",
        "html_title": "Remote Mac のサインインコード",
        "preheader": "サインインコード: {code}（有効期限 10 分）",
        "eyebrow": "サインインコード",
        "title_light": "アカウントに",
        "title_bold": "サインイン",
        "body": "Remote Mac のサインイン画面にこのコードを入力してください。有効期限は 10 分で、1 回だけ使えます。",
        "warning": "このコードは誰にも教えないでください。こちらから尋ねることはありません。",
        "ignore": "心当たりがない場合は、このメールを無視してください。コードがなければ誰もアカウントにサインインできません。",
    },
    "ko": {
        "subject": "Remote Mac 로그인 코드: {code}",
        "html_title": "Remote Mac 로그인 코드",
        "preheader": "로그인 코드: {code}. 10분 동안 유효해요.",
        "eyebrow": "로그인 코드",
        "title_light": "계정에 ",
        "title_bold": "로그인",
        "body": "Remote Mac 로그인 화면에 이 코드를 입력하세요. 코드는 10분 동안 유효하고 한 번만 쓸 수 있어요.",
        "warning": "이 코드는 누구에게도 알려 주지 마세요. 저희는 코드를 절대 묻지 않아요.",
        "ignore": "직접 요청하지 않았다면 이 이메일은 무시해도 돼요. 코드 없이는 누구도 계정에 들어갈 수 없어요.",
    },
    "zh-Hans": {
        "subject": "你的 Remote Mac 登录验证码：{code}",
        "html_title": "你的 Remote Mac 登录验证码",
        "preheader": "登录验证码：{code}，10 分钟内有效。",
        "eyebrow": "登录验证码",
        "title_light": "登录",
        "title_bold": "你的账户",
        "body": "请在 Remote Mac 的登录界面输入此验证码。验证码 10 分钟内有效，仅可使用一次。",
        "warning": "请勿将验证码告诉任何人，我们绝不会向你索要。",
        "ignore": "如果这不是你本人的操作，可以忽略此邮件；没有验证码，任何人都无法登录你的账户。",
    },
}
MAIL_LANGUAGES = tuple(MAIL_TEXTS)


def _offered(tag):
    """The mail language a language tag such as de-DE or zh-Hans-CN asks for, or None."""
    if not isinstance(tag, str):
        return None
    parts = tag.strip().replace("_", "-").lower().split("-")
    if not parts or not parts[0]:
        return None
    if parts[0] == "zh":
        # Only simplified script is written; Taiwan, Hong Kong and Macau read traditional.
        rest = set(parts[1:])
        if "hant" in rest or rest & {"tw", "hk", "mo"}:
            return None
        return "zh-Hans"
    if parts[0] == "pt":
        return "pt-BR"
    return parts[0] if parts[0] in MAIL_TEXTS else None


def mail_language(chosen, accept_language):
    """The language the sign-in mail goes out in: the one picked in the app, else the best the
    request's Accept-Language offers, else English."""
    picked = _offered(chosen)
    if picked:
        return picked
    if isinstance(accept_language, str):
        ranked = []
        for position, item in enumerate(accept_language.split(",")[:20]):
            tag, _, params = item.partition(";")
            quality = 1.0
            params = params.strip()
            if params.startswith("q="):
                try:
                    quality = float(params[2:])
                except ValueError:
                    continue
            if quality > 0:
                ranked.append((-quality, position, tag))
        for _, _, tag in sorted(ranked):
            offered = _offered(tag)
            if offered:
                return offered
    return "en"


def code_message(sender, email, code, language="en"):
    """The sign-in mail: plain text for every program, and the same in the app's look for those that show it."""
    texts = MAIL_TEXTS.get(language) or MAIL_TEXTS["en"]
    language = language if language in MAIL_TEXTS else "en"
    page = MAIL_HTML.replace("{lang}", language)
    for name, value in texts.items():
        if name != "subject":
            page = page.replace("{" + name + "}", html.escape(value, quote=False))
    return {
        "from": sender,
        "to": [email],
        "subject": texts["subject"].replace("{code}", code),
        "text": (
            f"{texts['subject'].replace('{code}', code)}\n\n"
            f"{texts['body']}\n{texts['warning']}\n\n"
            f"{texts['ignore']}\n\n"
            "selamet.dev"
        ),
        # The code is six digits made here, so nothing from outside ends up in the markup.
        "html": page.replace("{code}", code),
    }


class ResendMailer:
    def __init__(self, api_key, sender):
        self.api_key, self.sender = api_key, sender

    def send_code(self, email, code, language="en"):
        request = urllib.request.Request(
            "https://api.resend.com/emails",
            data=json.dumps(code_message(self.sender, email, code, language)).encode(),
            headers={
                "Authorization": f"Bearer {self.api_key}",
                "Content-Type": "application/json",
                # The mail service turns away Python's default agent.
                "User-Agent": "remote-mac-accounts/1.0",
            },
        )
        try:
            urllib.request.urlopen(request, timeout=10).close()
        except urllib.error.HTTPError as error:
            # Its answer says why: an unverified domain, a key without the right to send, and so on.
            raise OSError(f"{error.code} {error.read(500).decode(errors='replace')}") from None


# DER header of a SHA-256 DigestInfo, as PKCS #1 v1.5 signatures carry it.
SHA256_PREFIX = bytes.fromhex("3031300d060960864801650304020105000420")
APPLE_ISSUER = "https://appleid.apple.com"
APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys"
APPLE_KEYS_LIFETIME = 3600
APPLE_REFETCH_WAIT = 60


def _unbase64url(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def fetch_apple_keys():
    request = urllib.request.Request(APPLE_KEYS_URL, headers={"User-Agent": "remote-mac-accounts/1.0"})
    with urllib.request.urlopen(request, timeout=10) as response:
        return json.loads(response.read(1 << 20))["keys"]


class AppleVerifier:
    """Checks the identity tokens Sign in with Apple hands an app, against Apple's published keys."""

    def __init__(self, audiences, fetch=fetch_apple_keys, clock=time.time):
        self.audiences, self.fetch, self.clock = set(audiences), fetch, clock
        self.lock = threading.Lock()
        self.keys, self.fetched = {}, None

    def _key(self, kid):
        with self.lock:
            now = self.clock()
            stale = self.fetched is None or now - self.fetched > APPLE_KEYS_LIFETIME
            # Apple changes its keys now and then; an unknown one is worth one look, not one per call.
            unseen = kid not in self.keys and self.fetched is not None and now - self.fetched >= APPLE_REFETCH_WAIT
            if stale or unseen:
                try:
                    fetched = self.fetch()
                except Exception as error:
                    print(f"error: Apple's keys could not be fetched: {error}", flush=True)
                    if self.fetched is None:
                        raise Refusal(502, "apple_unreachable")
                else:
                    self.keys = {
                        k["kid"]: (int.from_bytes(_unbase64url(k["n"]), "big"), int.from_bytes(_unbase64url(k["e"]), "big"))
                        for k in fetched
                        if k.get("kty") == "RSA"
                    }
                    self.fetched = now
            return self.keys.get(kid)

    def claims(self, token):
        """What a genuine token says; anything else is refused without saying which check failed."""
        try:
            head, body, signature = token.split(".")
            header = json.loads(_unbase64url(head))
            # Only the one algorithm Apple signs with: never "none", never a shared-secret one.
            if header.get("alg") != "RS256" or not isinstance(header.get("kid"), str):
                raise ValueError("algorithm")
            key = self._key(header["kid"])
            if key is None:
                raise ValueError("key")
            modulus, exponent = key
            size = (modulus.bit_length() + 7) // 8
            if modulus.bit_length() < 2048 or exponent < 3:
                raise ValueError("weak key")
            signature = _unbase64url(signature)
            if len(signature) != size:
                raise ValueError("signature size")
            digest = hashlib.sha256(f"{head}.{body}".encode()).digest()
            # The whole padded block is rebuilt and compared, so nothing can hide in the padding.
            expected = b"\x00\x01" + b"\xff" * (size - 3 - len(SHA256_PREFIX) - 32) + b"\x00" + SHA256_PREFIX + digest
            if pow(int.from_bytes(signature, "big"), exponent, modulus).to_bytes(size, "big") != expected:
                raise ValueError("signature")
            claims = json.loads(_unbase64url(body))
            audience = claims.get("aud")
            good = (
                claims.get("iss") == APPLE_ISSUER
                and isinstance(audience, str)
                and audience in self.audiences
                and isinstance(claims.get("exp"), (int, float))
                and claims["exp"] > self.clock()
                and isinstance(claims.get("sub"), str)
                and claims["sub"]
                and isinstance(claims.get("email"), str)
                and claims.get("email_verified") in (True, "true")
                and isinstance(claims.get("nonce"), str)
            )
            if not good:
                raise ValueError("claims")
            return claims
        except Refusal:
            raise
        except Exception:
            raise Refusal(401, "bad_apple_token") from None


def _digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def _size(text):
    """How many bytes text is base64 for; None when it is not base64."""
    if not isinstance(text, str):
        return None
    try:
        return len(base64.b64decode(text, validate=True))
    except (binascii.Error, ValueError):
        return None


def _blob(text, length):
    """Whether text is base64 for exactly `length` bytes."""
    return _size(text) == length


class Accounts:
    def __init__(self, path, mailer, clock=time.time, apple=None):
        self.mailer, self.clock, self.apple = mailer, clock, apple
        self.lock = threading.Lock()
        # Wakes the calls that wait for a request or for its answer.
        self.changed = threading.Condition(self.lock)
        self.requests = {}
        self.asked_people = {}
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
            self.changed.notify_all()

    # Signing in

    def start(self, email, address, language="en"):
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
        try:
            self.mailer.send_code(email, code, language)
        except Exception as error:
            # Nothing reached the person, so the minute's wait and the code itself are taken back.
            print(f"error: mail to {email} failed: {error}", flush=True)
            with self.lock:
                self.db.execute("DELETE FROM codes WHERE email = ?", (email,))
            raise Refusal(502, "mail_failed")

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
                token, identifier = self._add_device(account, name, kind, key, now)
                self.db.execute("DELETE FROM codes WHERE email = ?", (email,))
                self.db.execute("COMMIT")
            except BaseException:
                self.db.execute("ROLLBACK")
                raise
        return {"token": token, "email": email, "device_id": identifier}

    def _add_device(self, account, name, kind, key, now):
        """Puts the device on the account, inside the caller's transaction; a device seen before starts afresh."""
        self.db.execute("DELETE FROM devices WHERE account = ? AND key = ?", (account, key))
        count = self.db.execute("SELECT COUNT(*) FROM devices WHERE account = ?", (account,)).fetchone()[0]
        if count >= DEVICES_PER_ACCOUNT:
            raise Refusal(409, "too_many_devices")
        token, identifier = secrets.token_urlsafe(32), secrets.token_urlsafe(12)
        self.db.execute(
            "INSERT INTO devices (id, account, name, kind, key, token, seen) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (identifier, account, name, kind, key, _digest(token), now),
        )
        return token, identifier

    def apple_sign_in(self, identity_token, device):
        if self.apple is None:
            raise Refusal(404, "not_found")
        name, kind, key = self._device(device)
        claims = self.apple.claims(identity_token)
        # The token names the device it was made for, so one lifted from elsewhere signs nothing else in.
        made_for = hashlib.sha256(base64.b64decode(key)).hexdigest()
        if not hmac.compare_digest(claims["nonce"], made_for):
            raise Refusal(401, "bad_apple_token")
        try:
            email = self._email(claims["email"])
        except Refusal:
            raise Refusal(401, "bad_apple_token") from None
        now = self.clock()
        with self.lock:
            self.db.execute("BEGIN")
            try:
                known = self.db.execute("SELECT account FROM apple_people WHERE sub = ?", (claims["sub"],)).fetchone()
                if known:
                    account = known[0]
                    email = self.db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
                else:
                    # Apple vouches for the address, so it opens the account the same address made by mail.
                    self.db.execute("INSERT OR IGNORE INTO accounts (email, created) VALUES (?, ?)", (email, now))
                    account = self.db.execute("SELECT id FROM accounts WHERE email = ?", (email,)).fetchone()[0]
                    self.db.execute("INSERT INTO apple_people (sub, account) VALUES (?, ?)", (claims["sub"], account))
                token, identifier = self._add_device(account, name, kind, key, now)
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
        # One Mac app both connects and can be controlled; which of the two a Mac is changes as its owner
        # turns sharing on and off. Nothing else changes kind.
        kind = changes.get("kind")
        if kind is not None and kind not in MAC_KINDS:
            raise Refusal(400, "bad_device")
        with self.lock:
            _, current = self._signed_in(token)
            if kind is not None:
                was = self.db.execute("SELECT kind FROM devices WHERE id = ?", (current,)).fetchone()[0]
                if was not in MAC_KINDS:
                    raise Refusal(400, "bad_device")
                self.db.execute("UPDATE devices SET kind = ? WHERE id = ?", (kind, current))
            if name is not None:
                self.db.execute("UPDATE devices SET name = ? WHERE id = ?", (name.strip(), current))
            if relay_id is not None:
                self.db.execute("UPDATE devices SET relay_id = ? WHERE id = ?", (relay_id, current))

    def sign_out(self, token):
        with self.lock:
            _, current = self._signed_in(token)
            self.db.execute("DELETE FROM devices WHERE id = ?", (current,))
            self._drop_requests(lambda r: current in (r["from_device"], r["to_device"]))

    def remove_device(self, token, identifier):
        with self.lock:
            account, _ = self._signed_in(token)
            removed = self.db.execute("DELETE FROM devices WHERE id = ? AND account = ?", (identifier, account)).rowcount
            self._drop_requests(lambda r: identifier in (r["from_device"], r["to_device"]))
        if not removed:
            raise Refusal(404, "not_found")

    def delete_account(self, token):
        with self.lock:
            account, _ = self._signed_in(token)
            email = self.db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
            self.db.execute("DELETE FROM codes WHERE email = ?", (email,))
            self.db.execute("DELETE FROM accounts WHERE id = ?", (account,))
            self._drop_requests(lambda r: account in (r["from_account"], r["to_account"]))

    # Asking to connect

    def ask(self, token, email, device, key, signature):
        if not _blob(key, 32) or not _blob(signature, 64) or (email is None) == (device is None):
            raise Refusal(400, "bad_request")
        if email is not None:
            email = self._email(email)
        now = self.clock()
        with self.lock:
            account, current = self._signed_in(token)
            name, device_key = self.db.execute("SELECT name, key FROM devices WHERE id = ?", (current,)).fetchone()
            from_email = self.db.execute("SELECT email FROM accounts WHERE id = ?", (account,)).fetchone()[0]
            if device is not None:
                row = self.db.execute(
                    "SELECT 1 FROM devices WHERE id = ? AND account = ? AND kind = 'mac-host'", (device, account)
                ).fetchone()
                if row is None:
                    raise Refusal(404, "not_found")
                to_account, target = account, ("device", device)
            else:
                row = self.db.execute("SELECT id FROM accounts WHERE email = ?", (email,)).fetchone()
                # An address nobody uses gets a request nobody will see, so asking tells nothing about who has an account.
                to_account, target = (row[0] if row else None), ("email", email)
            own = to_account == account
            if not own:
                who = (account, email)
                recent = [at for at in self.asked_people.get(who, []) if now - at < 3600]
                if len(recent) >= REQUESTS_PER_PERSON_PER_HOUR:
                    raise Refusal(429, "too_many")
                self.asked_people[who] = recent + [now]
            self._drop_requests(lambda r: r["from_device"] == current and r["target"] == target)
            self._drop_requests(lambda r: now - r["created"] > 2 * REQUEST_LIFETIME)
            identifier = secrets.token_urlsafe(12)
            self.requests[identifier] = {
                "id": identifier,
                "from_account": account,
                "from_device": current,
                "to_account": to_account,
                "to_device": device,
                "target": target,
                "email": from_email,
                "device_name": name,
                "device_key": device_key,
                "key": key,
                "signature": signature,
                "own": own,
                "created": now,
                "state": "pending",
            }
            self.changed.notify_all()
        return {"id": identifier, "expires_in": REQUEST_LIFETIME}

    def incoming(self, token, wait):
        """The requests waiting for this Mac's answer; with none, waits up to `wait` seconds for one."""
        deadline = time.monotonic() + min(max(wait, 0), WAIT_LIMIT)
        with self.lock:
            account, current = self._signed_in(token)
            kind = self.db.execute("SELECT kind FROM devices WHERE id = ?", (current,)).fetchone()[0]
            while True:
                now = self.clock()
                found = [
                    r for r in self.requests.values()
                    if kind == "mac-host" and self._is_for(r, account, current) and self._pending(r, now)
                ]
                remaining = deadline - time.monotonic()
                if found or remaining <= 0 or kind != "mac-host":
                    break
                self.changed.wait(remaining)
        shown = ("id", "email", "device_name", "device_key", "key", "signature", "own")
        return {"requests": [{field: r[field] for field in shown} for r in sorted(found, key=lambda r: r["created"])]}

    def answer(self, token, identifier, accept, sealed):
        if not isinstance(accept, bool):
            raise Refusal(400, "bad_request")
        if accept and not 0 < (_size(sealed) or 0) <= SEALED_LIMIT:
            raise Refusal(400, "bad_request")
        with self.lock:
            account, current = self._signed_in(token)
            name, kind = self.db.execute("SELECT name, kind FROM devices WHERE id = ?", (current,)).fetchone()
            request = self.requests.get(identifier)
            if request is None or kind != "mac-host" or not self._is_for(request, account, current):
                raise Refusal(404, "not_found")
            if request["state"] != "pending":
                raise Refusal(409, "answered")
            if not self._pending(request, self.clock()):
                raise Refusal(404, "not_found")
            request["state"] = "accepted" if accept else "denied"
            request["answered_by"] = name
            if accept:
                request["sealed"] = sealed
            self.changed.notify_all()

    def status(self, token, identifier, wait):
        """How a request made by this device stands; while it is pending, waits up to `wait` seconds for an answer."""
        deadline = time.monotonic() + min(max(wait, 0), WAIT_LIMIT)
        with self.lock:
            _, current = self._signed_in(token)
            while True:
                request = self.requests.get(identifier)
                if request is None or request["from_device"] != current:
                    raise Refusal(404, "not_found")
                remaining = deadline - time.monotonic()
                if not self._pending(request, self.clock()) or remaining <= 0:
                    break
                self.changed.wait(remaining)
            if request["state"] == "pending":
                return {"state": "expired" if not self._pending(request, self.clock()) else "pending"}
            body = {"state": request["state"], "device_name": request["answered_by"]}
            if "sealed" in request:
                body["sealed"] = request["sealed"]
            return body

    @staticmethod
    def _pending(request, now):
        return request["state"] == "pending" and now - request["created"] <= REQUEST_LIFETIME

    @staticmethod
    def _is_for(request, account, device):
        return request["to_account"] == account and request["to_device"] in (None, device)

    def _drop_requests(self, matches):
        """Call with the lock held."""
        for identifier in [i for i, r in self.requests.items() if matches(r)]:
            del self.requests[identifier]
        self.changed.notify_all()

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
        self.body_left = True
        try:
            path, _, query = self.path.partition("?")
            self.query = urllib.parse.parse_qs(query)
            status, body = 200, self._route(method, path) or {}
        except Refusal as refusal:
            status, body = refusal.status, refusal.body
        except Exception as error:  # A fault of ours must not take the connection down with it.
            print(f"error: {method} {self.path}: {error!r}", flush=True)
            status, body = 500, {"error": "server"}
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if status == 413 and getattr(self, "body_left", True):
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
            body = self._body()
            language = mail_language(body.get("language"), self.headers.get("Accept-Language"))
            return service.start(body.get("email"), self._address(), language)
        if (method, path) == ("POST", "/v1/auth/verify"):
            body = self._body()
            return service.verify(body.get("email"), body.get("code"), body.get("device"))
        if (method, path) == ("POST", "/v1/auth/apple"):
            body = self._body()
            return service.apple_sign_in(body.get("identity_token"), body.get("device"))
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
        if (method, path) == ("POST", "/v1/requests"):
            body = self._body()
            return service.ask(self._token(), body.get("email"), body.get("device"), body.get("key"), body.get("signature"))
        if (method, path) == ("GET", "/v1/requests/incoming"):
            return service.incoming(self._token(), self._wait())
        if path.startswith("/v1/requests/"):
            identifier, _, action = path[len("/v1/requests/"):].partition("/")
            if method == "GET" and not action:
                return service.status(self._token(), identifier, self._wait())
            if method == "POST" and action == "answer":
                body = self._body()
                return service.answer(self._token(), identifier, body.get("accept"), body.get("sealed"))
        raise Refusal(404, "not_found")

    def _wait(self):
        try:
            return float(self.query.get("wait", ["0"])[0])
        except ValueError:
            raise Refusal(400, "bad_request")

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
            # Read a modestly oversized body anyway, so the caller gets the answer instead of a reset.
            if 0 < length <= DISCARD_LIMIT:
                remaining = length
                while remaining > 0:
                    chunk = self.rfile.read(min(remaining, 65536))
                    if not chunk:
                        break
                    remaining -= len(chunk)
                self.body_left = remaining > 0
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


# The apps whose Apple sign-ins are taken: a token says which app it was made for.
APPLE_APPS = "com.selametsamli.remotemac.ios,com.selametsamli.remotemac,com.selametsamli.remotemac.host,com.selametsamli.remotemac.client"


def apple_audiences(environment):
    return [a.strip() for a in environment.get("APPLE_AUDIENCES", APPLE_APPS).split(",") if a.strip()]


def main():
    key = os.environ.get("RESEND_API_KEY")
    sender = os.environ.get("MAIL_FROM", "Remote Mac <remotemac@selamet.dev>")
    mailer = ResendMailer(key, sender) if key else LogMailer()
    accounts = Accounts(os.environ.get("ACCOUNTS_DB", "accounts.db"), mailer, apple=AppleVerifier(apple_audiences(os.environ)))
    port = int(os.environ.get("PORT", "47820"))
    serve(accounts, os.environ.get("BIND", "0.0.0.0"), port)
    print(f"accounts listening on {port}, mail via {type(mailer).__name__}", flush=True)
    threading.Event().wait()


if __name__ == "__main__":
    main()
