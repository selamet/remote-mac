# Security policy

Remote Mac gives another device control of a Mac, so security reports are taken seriously and answered first.

## Reporting a vulnerability

Please report it privately through GitHub: on this repository's **Security** tab choose
**Report a vulnerability**. Do not open a public issue.

Include what an attacker needs (same network, a pairing code, a relay connection, an account), the steps to
reproduce it, and what they gain. A proof of concept helps.

You can expect an acknowledgement within three days, and a fix or a plan within two weeks for anything serious.
Once a fix has shipped you will be credited, unless you would rather not be.

## Scope

In scope:

- The session protocol and its encryption (`Sources/RemoteKit`, `Sources/RemoteHostCore`, `Sources/RemoteClientCore`)
- Pairing, device approval and guest access
- The relay server (`relay/`) and the account service (`accounts/`)
- The Mac and iOS apps

Out of scope:

- Someone who already holds the pairing key *and* a device the Mac's owner approved. That is the access the owner
  granted; see [docs/security.md](docs/security.md) for what each secret allows.
- Denial of service by flooding the public relay or account service with traffic.
- Problems that require a jailbroken device or a Mac with System Integrity Protection turned off.

## How it is protected

[docs/security.md](docs/security.md) describes the keys, the handshake, what the relay and the account service can and
cannot see, and the known limits.
