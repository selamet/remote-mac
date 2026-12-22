# Running your own relay and account service

The official apps use `relay.remotemac.selamet.dev` and `api.remotemac.selamet.dev`. You can run both yourself, for
example to keep all traffic on your own server. On the same network neither is needed: devices talk to the Mac
directly.

Both servers are a single Python file with no dependencies, and each folder has a `Dockerfile` and `compose.yml`.

## The relay

```bash
cd relay
docker compose up -d --build
```

Open TCP 47810 and UDP 47811 on the server's firewall. The relay keeps nothing on disk and needs no TLS: what it
forwards is already sealed end to end.

## The account service

```bash
cd accounts
cat > .env <<'EOF'
RESEND_API_KEY=re_...                     # optional: without it, codes are only written to the log
MAIL_FROM=Remote Mac <remote@example.com>
APPLE_AUDIENCES=com.example.remotemac.ios,com.example.remotemac
EOF
docker compose up -d --build
```

It listens on `127.0.0.1:47820` only. Put a TLS proxy in front of it; with Caddy:

```
api.remote.example.com {
	reverse_proxy 127.0.0.1:47820
}
```

The proxy must pass the caller's address in `X-Forwarded-For` (Caddy does by default); the per-caller limits use it.
The database lives in the `accounts-data` Docker volume. See [accounts/README.md](../accounts/README.md) for every
setting and endpoint.

## Pointing the apps at your servers

The addresses are constants in the shared package. Change them and build the apps yourself
(see [building.md](building.md)):

| What | Where |
|---|---|
| Relay | `RelayRoute.standard` in `Sources/RemoteKit/Relay.swift` |
| Account service | `AccountClient.standard` in `Sources/RemoteKit/AccountClient.swift` |

Every device in a pairing must use the same relay. Sign in with Apple only works for the bundle identifiers listed in
`APPLE_AUDIENCES`, and needs your own Apple developer team.
