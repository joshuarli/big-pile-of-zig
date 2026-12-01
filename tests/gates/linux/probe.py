#!/usr/bin/env python3
"""Negative and positive controls for the Linux gate isolation."""

import socket
import sys
from pathlib import Path

SUCCESS = "gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable"


def check_loopback() -> None:
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    port = listener.getsockname()[1]
    client = socket.create_connection(("127.0.0.1", port), timeout=5)
    accepted, _ = listener.accept()
    try:
        client.sendall(b"peer")
        if accepted.recv(4) != b"peer":
            raise AssertionError("loopback TCP exchanged the wrong bytes")
    finally:
        client.close()
        accepted.close()
        listener.close()


def check_unix() -> None:
    left, right = socket.socketpair(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        left.sendall(b"peer")
        if right.recv(4) != b"peer":
            raise AssertionError("AF_UNIX exchanged the wrong bytes")
    finally:
        left.close()
        right.close()


def check_egress() -> None:
    external = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    external.settimeout(5)
    try:
        external.connect(("1.1.1.1", 443))
    except OSError:
        return
    finally:
        external.close()
    raise AssertionError("external TCP egress succeeded inside the isolated namespace")


def main() -> int:
    try:
        if len(sys.argv) > 1 and (Path(sys.argv[1]) / "marker").exists():
            raise AssertionError("the denied source is visible inside the isolated namespace")
        check_loopback()
        check_unix()
        check_egress()
    except (AssertionError, OSError) as exc:
        print("gate linux: FAIL; %s" % exc, file=sys.stderr)
        return 1
    print(SUCCESS)
    return 0


if __name__ == "__main__":
    sys.exit(main())
