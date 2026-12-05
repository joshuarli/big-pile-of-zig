import argparse
import socket
import ssl
import sys

HOST = "127.0.0.1"
RESPONSE = b"HTTP/1.0 200 OK\r\nContent-Length: 5\r\n\r\nhello"


def require_rustls() -> None:
    if not ssl.OPENSSL_VERSION.startswith("Rustls "):
        raise RuntimeError(f"Rustls peer required, got {ssl.OPENSSL_VERSION}")


def configure(context: ssl.SSLContext, args: argparse.Namespace) -> None:
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.maximum_version = ssl.TLSVersion.TLSv1_3
    if args.suite:
        context.set_ciphersuites(args.suite)
    if args.group:
        context.set_groups(args.group)
    if args.alpn:
        context.set_alpn_protocols([args.alpn])


def check_negotiation(peer: ssl.SSLSocket, args: argparse.Namespace) -> None:
    if peer.version() != "TLSv1.3":
        raise RuntimeError(f"unexpected TLS version: {peer.version()}")
    negotiated = peer.cipher()
    if args.suite and (negotiated is None or negotiated[0] != args.suite):
        raise RuntimeError(f"unexpected cipher suite: {negotiated}")
    if args.group and peer.group() != args.group:
        raise RuntimeError(f"unexpected group: {peer.group()}")
    if args.alpn and peer.selected_alpn_protocol() != args.alpn:
        raise RuntimeError(f"unexpected ALPN: {peer.selected_alpn_protocol()}")


def server(args: argparse.Namespace) -> None:
    require_rustls()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    configure(context, args)
    context.load_cert_chain(args.cert, args.key)
    if args.require_cert:
        context.verify_mode = ssl.CERT_REQUIRED
        context.load_verify_locations(args.client_ca)
    with socket.create_server((HOST, args.port)) as listener:
        listener.settimeout(10)
        connection, _ = listener.accept()
        with connection:
            connection.settimeout(10)
            with context.wrap_socket(connection, server_side=True) as peer:
                check_negotiation(peer, args)
                request = peer.recv(4096)
                if not request.startswith(b"GET "):
                    raise RuntimeError(f"unexpected request: {request!r}")
                peer.sendall(RESPONSE)


def client(args: argparse.Namespace) -> None:
    require_rustls()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    configure(context, args)
    if args.cert:
        context.load_cert_chain(args.cert, args.key)
    with socket.create_connection((HOST, args.port), timeout=10) as connection:
        with context.wrap_socket(connection, server_hostname=args.hostname) as peer:
            check_negotiation(peer, args)
            peer.sendall(b"GET / HTTP/1.0\r\n\r\n")
            response = peer.recv(4096)
            if b"hello" not in response:
                raise RuntimeError(f"response missing body: {response!r}")
            sys.stdout.buffer.write(response)
            sys.stdout.buffer.flush()


def parser() -> argparse.ArgumentParser:
    result = argparse.ArgumentParser()
    commands = result.add_subparsers(dest="command", required=True)
    for name in ("server", "client"):
        command = commands.add_parser(name)
        command.add_argument("port", type=int)
        command.add_argument("--suite")
        command.add_argument("--group")
        command.add_argument("--alpn", default="http/1.1")
        command.add_argument("--cert")
        command.add_argument("--key")
        command.add_argument("--hostname", default="test.local")
        command.add_argument("--require-cert", action="store_true")
        command.add_argument("--client-ca")
    return result


def main() -> None:
    args = parser().parse_args()
    if args.command == "server":
        server(args)
    else:
        client(args)


if __name__ == "__main__":
    main()
