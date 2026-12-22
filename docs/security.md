# Security model

Remote Mac lets another device see and control a Mac, so who can get in, and what everything in between can see,
matters more than anything else. This page describes the design as the code implements it. All cryptography is
Apple's CryptoKit.

## The secrets

| Secret | Where it lives | What it allows |
|---|---|---|
| **Pairing key**: 256 random bits | The Mac's keychain; each paired device's keychain | Starting a session handshake with that Mac, and finding it on the relay |
| **Device key**: a Curve25519 signing key pair | Each device's keychain; the Mac keeps only the public half of devices it trusts | Proving which device is connecting |
| **Session keys**: derived per session | Memory only | Reading and writing that one session |

The pairing key is created on the Mac and handed over out of band: as a QR code, as a link, or sealed through the
account service (below). It never travels over a session.

Holding the pairing key is **not** enough to use the Mac. A device the Mac has not seen before is stopped at an
approval prompt on the Mac itself; only a device whose key the owner approved, or that was let in for one session,
gets through.

## The handshake

1. The device opens the control connection (TCP) and sends `hello` with the protocol version and a 32-byte random
   nonce.
2. The Mac answers with its own 32-byte nonce and a proof that it knows the pairing key.
3. The device checks that proof and sends its own.
4. Both sides now derive the session keys and everything after this point is encrypted.
5. The device sends `identify`: its public key, its name, and a signature over a transcript that includes both
   nonces, so a recorded signature is useless in another session.
6. If that key is trusted (or holds a guest pass), the session starts. Otherwise the Mac shows an approval prompt
   with a four-digit code that the device shows too, so the owner can tell they are approving the device in front of
   them. Unanswered prompts expire after 60 seconds.

Details:

- The proofs are HMAC-SHA256 under a key derived with HKDF-SHA256 from the pairing key, salted with both nonces, and
  are compared in constant time. A Mac that does not know the key cannot pass as the real one.
- The approval code is an HMAC of the device's public key under a key derived from the same session.
- A failed proof or signature ends the connection without telling the other side anything else.

See `SessionKeys` in `Sources/RemoteKit/SessionCrypto.swift` and the state machine in
`Sources/RemoteHostCore/HostSession.swift`.

## Encryption of a session

- Four keys are derived with HKDF-SHA256 per session: one per direction for the control channel, and one per
  direction for the media channel, so the two never share a counter.
- Every packet is sealed with **ChaCha20-Poly1305**. The nonce is a 64-bit packet counter, sent in the clear in front
  of the ciphertext.
- The receiver rejects replays and duplicates with a 64-packet sliding window, and only an authenticated packet may
  move that window.
- Video, sound and input are UDP datagrams sealed one by one; a lost datagram costs a frame, never the session.

## The relay

When the two devices are not on the same network, both connect **out** to the relay, so the Mac needs no open port
and no router setup.

- The Mac waits under an identifier derived from the pairing key with HKDF. The relay never sees the key itself,
  and only someone who holds the key can find the Mac.
- After a short preamble the relay forwards bytes in both directions. Those bytes are the ordinary sealed session:
  the relay cannot read or change them without the receiver noticing.
- The relay does see IP addresses, timing and packet sizes, as any network in between would.

## The account service (optional)

An account is an email address and the devices signed in with it. It exists so you can see your Macs on your other
devices and ask a Mac to let you in by email instead of scanning a code.

What it stores: the email address, each device's name, kind, public key and relay identifier, and the time it was
last seen. Sign-in codes and session tokens are stored only as hashes. Deleting the account in the app deletes all of
it.

Asking to connect through the service:

1. The device creates a one-time X25519 key pair and signs the public half with its device key.
2. The service delivers the request to the Mac, which shows who is asking. Nothing happens until its owner answers.
3. On yes, the Mac seals the pairing code (and whether the permission is for one session only) to the one-time key:
   X25519 key agreement, HKDF-SHA256, ChaCha20-Poly1305.
4. The service carries that sealed answer back. It cannot open it.

The service can therefore refuse to deliver requests, but it cannot grant itself or anyone else access to a Mac.

## Guest access

A device can be let in for **one session**. The pass is kept in memory only: it ends with the session, when nobody
uses it in time, or when the app quits. Nothing about it is written to disk.

## Known limits

- **No forward secrecy from the pairing key.** Session keys come from the pairing key and the two nonces. Someone who
  recorded a session's traffic *and* later steals the pairing key from a device can decrypt that recording. Making a
  new pairing key in the Mac app (Settings) makes old copies useless from then on.
- **Whoever is approved, is trusted.** An approved device can do anything the person at the Mac can, until it is
  removed from the Mac's list of devices.
- **The Mac's own permissions.** Remote Mac needs Screen Recording and Accessibility. macOS ties those permissions to
  the app's signature; a build you sign yourself asks for them again.
- **Metadata.** The relay and the account service see who talks to whom and when, though not what is said.

Found a problem? See [SECURITY.md](../SECURITY.md).
