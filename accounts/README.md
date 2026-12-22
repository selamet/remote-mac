# Account service

Optional accounts for Remote Mac. An account is an email address and the devices signed in with it. The service only
introduces devices to each other: it never holds a key that opens a session, and a Mac still asks its owner before
letting a new device in. People without an account keep pairing with a QR code or a link.

One Python file, standard library only, SQLite for storage.

- TCP 47820: plain HTTP, meant to be reached only through a TLS proxy on the same machine
- Data: `/data/accounts.db` in the container, kept in the `accounts-data` volume

## Endpoints

| Endpoint | What it does |
|---|---|
| `POST /v1/auth/start` `{email, language?}` | Mails a six-digit sign-in code, in the app's language |
| `POST /v1/auth/verify` `{email, code, device}` | Trades the code for a token and adds the device to the account |
| `POST /v1/auth/apple` `{identity_token, device}` | Signs in with an Apple identity token |
| `POST /v1/auth/signout` | Takes this device off the account |
| `GET /v1/me` | The email address and the account's devices |
| `DELETE /v1/me` | Deletes the account and everything stored about it |
| `PUT /v1/device` `{name?, relay_id?}` | Updates this device's name or relay identifier |
| `DELETE /v1/devices/<id>` | Takes another device off the account |
| `POST /v1/requests` `{email, device, key, signature}` | Asks someone's Mac to let this device in |
| `GET /v1/requests/incoming?wait=<s>` | Requests waiting for this Mac's owner (long poll) |
| `GET /v1/requests/<id>?wait=<s>` | The state of a request this device made (long poll) |
| `POST /v1/requests/<id>/answer` `{accept, sealed?}` | The Mac's answer, with the grant sealed to the asking device |

Every call except `start`, `verify` and `apple` carries `Authorization: Bearer <token>`.

## Limits

- A code is valid for 10 minutes, works once, and stops working after 5 wrong guesses
- One code a minute per address, 20 codes an hour per caller
- 20 devices per account
- Codes and tokens are stored only as hashes

## Running

```bash
docker compose up -d --build
```

Settings, read from the environment or `.env`:

| Variable | Default | Meaning |
|---|---|---|
| `RESEND_API_KEY` | none | Sends codes through [Resend]. Without it codes are only written to the log (development only) |
| `MAIL_FROM` | `Remote Mac <remotemac@selamet.dev>` | Sender of the code mail |
| `APPLE_AUDIENCES` | the official apps' bundle identifiers | Bundle identifiers allowed to sign in with Apple |
| `ACCOUNTS_DB` | `accounts.db` | Path of the SQLite database |
| `BIND`, `PORT` | `0.0.0.0`, `47820` | Where to listen |

[Resend]: https://resend.com

## Tests

```bash
python3 -m unittest test_accounts
```
