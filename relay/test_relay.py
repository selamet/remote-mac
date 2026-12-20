"""Tests for the relay, run against real sockets on localhost: cd relay && python3 -m unittest test_relay"""
import asyncio
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import relay_server as relay  # noqa: E402

HOST, CLIENT, PROBE = 1, 2, 3


def preamble(role, ident):
    return b"RMR1" + bytes([role]) + ident


class Datagrams(asyncio.DatagramProtocol):
    def __init__(self):
        self.received = asyncio.Queue()

    def datagram_received(self, data, addr):
        self.received.put_nowait(data)


class RelayTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.relay = relay.Relay(ping_interval=0.05, preamble_timeout=0.3)
        await self.relay.start("127.0.0.1", 0, 0)
        self.tcp, self.udp = self.relay.tcp_port, self.relay.udp_port

    async def asyncTearDown(self):
        await self.relay.stop()

    async def open(self, role, ident):
        reader, writer = await asyncio.open_connection("127.0.0.1", self.tcp)
        writer.write(preamble(role, ident))
        await writer.drain()
        return reader, writer

    async def paired(self, ident=b"A" * 16):
        host_r, host_w = await self.open(HOST, ident)
        await asyncio.sleep(0.02)
        client_r, client_w = await self.open(CLIENT, ident)
        answer = await asyncio.wait_for(client_r.readexactly(9), 1)
        self.assertEqual(answer[0], 1)
        token = answer[1:]
        # The waiting host hears pings (0) until the pairing (1) and the same token.
        while True:
            byte = await asyncio.wait_for(host_r.readexactly(1), 1)
            if byte == b"\x01":
                break
            self.assertEqual(byte, b"\x00")
        self.assertEqual(await asyncio.wait_for(host_r.readexactly(8), 1), token)
        # Held here so a test that ignores a stream does not close it by letting it go.
        self.streams = getattr(self, "streams", []) + [host_w, client_w]
        return (host_r, host_w), (client_r, client_w), token

    async def udp_socket(self):
        loop = asyncio.get_running_loop()
        transport, protocol = await loop.create_datagram_endpoint(Datagrams, remote_addr=("127.0.0.1", self.udp))
        self.addCleanup(transport.close)
        return transport, protocol

    async def test_bytes_pass_both_ways_once_paired(self):
        (host_r, host_w), (client_r, client_w), _ = await self.paired()
        client_w.write(b"hello from client")
        self.assertEqual(await asyncio.wait_for(host_r.readexactly(17), 1), b"hello from client")
        host_w.write(b"hello from host")
        self.assertEqual(await asyncio.wait_for(client_r.readexactly(15), 1), b"hello from host")

    async def test_a_client_learns_at_once_that_the_host_is_offline(self):
        client_r, _ = await self.open(CLIENT, b"B" * 16)
        self.assertEqual(await asyncio.wait_for(client_r.read(16), 1), b"\x02")

    async def test_a_probe_hears_that_the_host_waits_and_leaves_it_waiting(self):
        host_r, host_w = await self.open(HOST, b"A" * 16)
        await asyncio.sleep(0.02)
        probe_r, _ = await self.open(PROBE, b"A" * 16)
        self.assertEqual(await asyncio.wait_for(probe_r.read(16), 1), b"\x01")
        self.assertEqual(await asyncio.wait_for(probe_r.read(16), 1), b"")
        client_r, client_w = await self.open(CLIENT, b"A" * 16)
        self.assertEqual((await asyncio.wait_for(client_r.readexactly(9), 1))[:1], b"\x01")
        client_w.write(b"still here")
        self.assertEqual((await asyncio.wait_for(host_r.readexactly(19), 1))[9:], b"still here")

    async def test_a_probe_hears_that_nobody_waits(self):
        probe_r, _ = await self.open(PROBE, b"B" * 16)
        self.assertEqual(await asyncio.wait_for(probe_r.read(16), 1), b"\x02")
        self.assertEqual(await asyncio.wait_for(probe_r.read(16), 1), b"")

    async def test_a_client_never_reaches_a_host_with_another_id(self):
        await self.open(HOST, b"A" * 16)
        await asyncio.sleep(0.02)
        client_r, _ = await self.open(CLIENT, b"C" * 16)
        self.assertEqual(await asyncio.wait_for(client_r.read(16), 1), b"\x02")

    async def test_a_waiting_host_hears_pings(self):
        host_r, _ = await self.open(HOST, b"A" * 16)
        self.assertEqual(await asyncio.wait_for(host_r.readexactly(2), 1), b"\x00\x00")

    async def test_one_waiting_host_serves_one_client(self):
        await self.paired()
        second_r, _ = await self.open(CLIENT, b"A" * 16)
        self.assertEqual(await asyncio.wait_for(second_r.read(16), 1), b"\x02")

    async def test_when_one_end_closes_the_other_is_closed(self):
        (host_r, _), (_, client_w), _ = await self.paired()
        client_w.close()
        self.assertEqual(await asyncio.wait_for(host_r.read(16), 1), b"")

    async def test_a_bad_preamble_is_dropped(self):
        reader, writer = await asyncio.open_connection("127.0.0.1", self.tcp)
        writer.write(b"GET / HTTP/1.1\r\n\r\n" + b"x" * 8)
        self.assertEqual(await asyncio.wait_for(reader.read(16), 1), b"")

    async def test_a_silent_connection_is_dropped(self):
        reader, _ = await asyncio.open_connection("127.0.0.1", self.tcp)
        self.assertEqual(await asyncio.wait_for(reader.read(16), 1), b"")

    async def test_datagrams_pass_between_the_two_ends_of_a_session(self):
        _, _, token = await self.paired()
        host_t, host_p = await self.udp_socket()
        client_t, client_p = await self.udp_socket()
        host_t.sendto(b"RMRU" + token + bytes([HOST]))
        client_t.sendto(b"RMRU" + token + bytes([CLIENT]))
        await asyncio.sleep(0.05)
        client_t.sendto(b"input packet")
        self.assertEqual(await asyncio.wait_for(host_p.received.get(), 1), b"input packet")
        host_t.sendto(b"video packet")
        self.assertEqual(await asyncio.wait_for(client_p.received.get(), 1), b"video packet")

    async def test_datagrams_from_a_stranger_go_nowhere(self):
        _, _, token = await self.paired()
        host_t, host_p = await self.udp_socket()
        host_t.sendto(b"RMRU" + token + bytes([HOST]))
        stranger_t, _ = await self.udp_socket()
        stranger_t.sendto(b"RMRU" + b"\x00" * 8 + bytes([CLIENT]))
        stranger_t.sendto(b"not for you")
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(host_p.received.get(), 0.15)

    async def test_a_session_that_ended_stops_relaying(self):
        (_, host_w), _, token = await self.paired()
        host_t, _ = await self.udp_socket()
        client_t, client_p = await self.udp_socket()
        host_t.sendto(b"RMRU" + token + bytes([HOST]))
        client_t.sendto(b"RMRU" + token + bytes([CLIENT]))
        await asyncio.sleep(0.05)
        host_w.close()
        await asyncio.sleep(0.1)
        host_t.sendto(b"late")
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(client_p.received.get(), 0.15)
        self.assertEqual(self.relay.session_count, 0)

    async def test_too_many_waiting_hosts_are_refused(self):
        small = relay.Relay(max_waiting=2)
        await small.start("127.0.0.1", 0, 0)
        self.addAsyncCleanup(small.stop)
        readers = []
        for index in range(3):
            reader, writer = await asyncio.open_connection("127.0.0.1", small.tcp_port)
            writer.write(preamble(HOST, bytes([index]) * 16))
            readers.append(reader)
            await asyncio.sleep(0.02)
        self.assertEqual(await asyncio.wait_for(readers[2].read(16), 1), b"")


if __name__ == "__main__":
    unittest.main()
