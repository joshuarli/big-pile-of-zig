#!/usr/bin/env python3
"""Deterministic UDP DNS fixture for the XSH dns contract probe.

Serves direct A and AAAA answers, a two-hop CNAME chain ending in A, and a
truncated reply. The query ID is echoed, as a real recursive server does.
SIGINT, SIGTERM, SIGHUP or SIGQUIT stops the server after the current
datagram and ends the process through that signal, so a shell sees signal
death rather than a failure exit.
"""

import argparse
import os
import signal
import socket
import struct

stop_signal: int | None = None


def encode_name(name: str) -> bytes:
    return b"".join(bytes([len(label)]) + label.encode() for label in name.split(".")) + b"\0"


def question_name(query: bytes) -> str:
    labels = []
    at = 12
    while at < len(query) and query[at] != 0:
        length = query[at]
        labels.append(query[at + 1 : at + 1 + length].decode())
        at += 1 + length
    return ".".join(labels)


def record(owner: bytes, rtype: int, rdata: bytes, ttl: int = 60) -> bytes:
    return owner + struct.pack("!HHIH", rtype, 1, ttl, len(rdata)) + rdata


def response_for(query: bytes) -> bytes:
    ident, flags, qdcount, _, _, _ = struct.unpack("!HHHHHH", query[:12])
    question = query[12:]
    name = question_name(query)
    qtype = struct.unpack("!H", question[-4:-2])[0]

    answers = b""
    answer_count = 0
    if name == "fixture.test" and qtype == 1:
        flags = 0x8180
        answers = record(b"\xc0\x0c", 1, socket.inet_aton("192.0.2.10"))
        answer_count = 1
    elif name == "fixture.test" and qtype == 28:
        flags = 0x8180
        answers = record(b"\xc0\x0c", 28, socket.inet_pton(socket.AF_INET6, "2001:db8::42"))
        answer_count = 1
    elif name == "cname.test" and qtype == 1:
        flags = 0x8180
        alias = encode_name("alias.test")
        edge = encode_name("edge.test")
        answers = (
            record(b"\xc0\x0c", 5, alias)
            + record(alias, 5, edge)
            + record(edge, 1, socket.inet_aton("192.0.2.10"))
        )
        answer_count = 3
    elif name == "truncated.test" and qtype == 1:
        flags = 0x8380
    else:
        flags = 0x8183

    header = struct.pack("!HHHHHH", ident, flags, qdcount, answer_count, 0, 0)
    return header + question + answers


def request_stop(signum: int, _frame: object) -> None:
    global stop_signal
    if stop_signal is not None:
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)
    stop_signal = signum


def main() -> None:
    parser = argparse.ArgumentParser(
        description="UDP DNS fixture for the XSH dns contract probe.",
        epilog=(
            "SIGINT, SIGTERM, SIGHUP or SIGQUIT stops the server after the "
            "current datagram; a second signal forces an immediate exit by "
            "that signal."
        ),
    )
    parser.add_argument("--port", type=int, default=15353, help="loopback UDP port to bind")
    args = parser.parse_args()
    for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT):
        signal.signal(signum, request_stop)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(0.25)
        sock.bind(("127.0.0.1", args.port))
        while stop_signal is None:
            try:
                query, peer = sock.recvfrom(512)
            except socket.timeout:
                continue
            sock.sendto(response_for(query), peer)
    if stop_signal is not None:
        signal.signal(stop_signal, signal.SIG_DFL)
        os.kill(os.getpid(), stop_signal)


if __name__ == "__main__":
    main()
