"""Remote Mac relay.

Lets a Mac behind a home router be reached from anywhere: the Mac and the device both connect
outwards to this server, which joins the two. The session between them is encrypted end to end,
so the relay only ever moves bytes it cannot read.

TCP: each side opens with b"RMR1" + role (1 host, 2 client) + a 16-byte id both derive from the
pairing key. A host waits and hears b"\\x00" pings; when a client with the same id arrives both
get b"\\x01" + an 8-byte session token and from then on every byte is passed across. A client
whose host is not waiting gets b"\\x02".
Role 3 only asks: it gets b"\\x01" if a host waits under that id, b"\\x02" if not, and the
waiting host is left as it is.

UDP: each side registers its address with b"RMRU" + token + role, and repeats that now and then.
Any other datagram from a registered address goes to the other end of its session.
"""
import asyncio
import logging
import os
import signal

MAGIC_TCP = b"RMR1"
MAGIC_UDP = b"RMRU"
HOST, CLIENT, PROBE = 1, 2, 3
PAIRED, OFFLINE, PING = b"\x01", b"\x02", b"\x00"

log = logging.getLogger("relay")


class Session:
    def __init__(self, token):
        self.token = token
        self.addresses = {}


class Datagrams(asyncio.DatagramProtocol):
    def __init__(self, relay):
        self.relay = relay
        self.transport = None

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, addr):
        relay = self.relay
        if len(data) == 13 and data[:4] == MAGIC_UDP:
            session = relay.sessions.get(data[4:12])
            role = data[12]
            if session is None or role not in (HOST, CLIENT):
                return
            old = session.addresses.get(role)
            if old != addr:
                if old is not None:
                    relay.routes.pop(old, None)
                session.addresses[role] = addr
                relay.routes[addr] = (session, role)
            return
        route = relay.routes.get(addr)
        if route is None or len(data) > relay.max_datagram:
            return
        session, role = route
        peer = session.addresses.get(CLIENT if role == HOST else HOST)
        if peer is not None:
            self.transport.sendto(data, peer)


class Relay:
    def __init__(self, ping_interval=20.0, preamble_timeout=5.0, max_waiting=256, max_sessions=64, max_datagram=2048):
        self.ping_interval = ping_interval
        self.preamble_timeout = preamble_timeout
        self.max_waiting = max_waiting
        self.max_sessions = max_sessions
        self.max_datagram = max_datagram
        self.waiting = {}   # id -> (reader, writer, claimed future)
        self.sessions = {}  # token -> Session
        self.routes = {}    # udp address -> (Session, role)
        self.server = None
        self.udp = None
        self.tcp_port = 0
        self.udp_port = 0
        self.tasks = set()

    @property
    def session_count(self):
        return len(self.sessions)

    async def start(self, address, tcp_port, udp_port):
        self.server = await asyncio.start_server(self._accept, address, tcp_port)
        self.tcp_port = self.server.sockets[0].getsockname()[1]
        loop = asyncio.get_running_loop()
        self.udp, _ = await loop.create_datagram_endpoint(lambda: Datagrams(self), local_addr=(address, udp_port))
        self.udp_port = self.udp.get_extra_info("sockname")[1]

    async def stop(self):
        self.server.close()
        for task in list(self.tasks):
            task.cancel()
        await asyncio.gather(*self.tasks, return_exceptions=True)
        await self.server.wait_closed()
        self.udp.close()

    async def _accept(self, reader, writer):
        task = asyncio.current_task()
        self.tasks.add(task)
        try:
            await self._serve(reader, writer)
        except (asyncio.IncompleteReadError, asyncio.TimeoutError, ConnectionError, OSError):
            pass
        except asyncio.CancelledError:
            pass
        finally:
            self.tasks.discard(task)
            self._close(writer)

    @staticmethod
    def _close(writer):
        try:
            writer.close()
        except Exception:
            pass

    async def _serve(self, reader, writer):
        head = await asyncio.wait_for(reader.readexactly(21), self.preamble_timeout)
        if head[:4] != MAGIC_TCP:
            return
        role, ident = head[4], head[5:]
        if role == HOST:
            await self._wait_as_host(ident, reader, writer)
        elif role == CLIENT:
            await self._join_as_client(ident, reader, writer)
        elif role == PROBE:
            # Only asks; the waiting connection stays as it is for a client to take.
            entry = self.waiting.get(ident)
            writer.write(PAIRED if entry is not None and not entry[2].done() else OFFLINE)
            await writer.drain()

    async def _wait_as_host(self, ident, reader, writer):
        previous = self.waiting.get(ident)
        if previous is None and len(self.waiting) >= self.max_waiting:
            return
        claimed = asyncio.get_running_loop().create_future()
        self.waiting[ident] = (reader, writer, claimed)
        if previous is not None and not previous[2].done():
            # The same Mac came back (new network, restart): the newer connection is the live one.
            previous[2].set_result(None)
        try:
            while True:
                try:
                    done = await asyncio.wait_for(asyncio.shield(claimed), self.ping_interval)
                    break
                except asyncio.TimeoutError:
                    # A client may have claimed this connection in the same instant; a ping now
                    # would land inside the session's own bytes.
                    if claimed.done():
                        done = claimed.result()
                        break
                    writer.write(PING)
                    await writer.drain()
        finally:
            if self.waiting.get(ident, (None, None, None))[2] is claimed:
                del self.waiting[ident]
        if done is None:
            return
        # A client took this connection; that side now owns it and tells us when it is over.
        await done

    async def _join_as_client(self, ident, reader, writer):
        entry = self.waiting.pop(ident, None)
        if entry is None or entry[2].done() or len(self.sessions) >= self.max_sessions:
            if entry is not None and not entry[2].done():
                self.waiting[ident] = entry
            writer.write(OFFLINE)
            await writer.drain()
            return
        host_reader, host_writer, claimed = entry
        finished = asyncio.get_running_loop().create_future()
        claimed.set_result(finished)
        token = os.urandom(8)
        session = Session(token)
        self.sessions[token] = session
        log.info("session opened (%d open)", len(self.sessions))
        try:
            host_writer.write(PAIRED + token)
            writer.write(PAIRED + token)
            await asyncio.gather(host_writer.drain(), writer.drain())
            pipes = [asyncio.ensure_future(self._pipe(reader, host_writer)),
                     asyncio.ensure_future(self._pipe(host_reader, writer))]
            try:
                # Either direction ending ends the session for both.
                await asyncio.wait(pipes, return_when=asyncio.FIRST_COMPLETED)
            finally:
                for pipe in pipes:
                    pipe.cancel()
                await asyncio.gather(*pipes, return_exceptions=True)
        finally:
            del self.sessions[token]
            for address in session.addresses.values():
                self.routes.pop(address, None)
            self._close(host_writer)
            if not finished.done():
                finished.set_result(None)
            log.info("session closed (%d open)", len(self.sessions))

    @staticmethod
    async def _pipe(reader, writer):
        try:
            while True:
                data = await reader.read(65536)
                if not data:
                    return
                writer.write(data)
                await writer.drain()
        except (ConnectionError, OSError):
            return


async def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    relay = Relay()
    await relay.start("0.0.0.0", int(os.environ.get("RELAY_TCP_PORT", "47810")), int(os.environ.get("RELAY_UDP_PORT", "47811")))
    log.info("relay listening on tcp %d, udp %d", relay.tcp_port, relay.udp_port)
    stop = asyncio.Event()
    for name in (signal.SIGTERM, signal.SIGINT):
        asyncio.get_running_loop().add_signal_handler(name, stop.set)
    await stop.wait()
    await relay.stop()


if __name__ == "__main__":
    asyncio.run(main())
