# Relay

Joins a Mac and a device that are not on the same network. Both connect **out** to the relay, so the Mac needs no open
port; the relay then forwards bytes between them. Sessions are encrypted end to end, so it cannot read them.

One Python file, standard library only.

- TCP 47810: control connections
- UDP 47811: video, sound and input datagrams

Set `RELAY_TCP_PORT` and `RELAY_UDP_PORT` to listen elsewhere.

## Running

```bash
docker compose up -d --build
```

## Tests

```bash
python3 -m unittest test_relay
```

See [docs/architecture.md](../docs/architecture.md) for how a session finds its way through the relay.
