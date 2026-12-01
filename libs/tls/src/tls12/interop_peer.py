import socket
import ssl
import sys


def main() -> None:
    port = int(sys.argv[1])
    cipher = sys.argv[2]
    if not ssl.OPENSSL_VERSION.startswith("Rustls "):
        raise RuntimeError(f"Rustls peer required, got {ssl.OPENSSL_VERSION}")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.maximum_version = ssl.TLSVersion.TLSv1_2
    context.set_ciphers(cipher)
    context.set_alpn_protocols(["http/1.1"])
    context.load_cert_chain("tests/fixtures/server.crt", "tests/fixtures/server.key")
    with socket.create_server(("127.0.0.1", port)) as listener:
        listener.settimeout(10)
        connection, _ = listener.accept()
        with connection:
            connection.settimeout(10)
            with context.wrap_socket(connection, server_side=True) as peer:
                negotiated = peer.cipher()
                if peer.version() != "TLSv1.2" or negotiated is None or negotiated[0] != cipher:
                    raise RuntimeError(f"unexpected negotiation: {peer.version()} {negotiated}")
                if peer.selected_alpn_protocol() != "http/1.1":
                    raise RuntimeError("unexpected ALPN")
                if peer.recv(4096):
                    peer.sendall(b"HTTP/1.0 200 OK\r\n\r\n" + b"hello" * 30)


if __name__ == "__main__":
    main()
