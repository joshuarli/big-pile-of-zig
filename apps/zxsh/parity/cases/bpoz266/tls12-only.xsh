let peer = """
import os
import socket
import ssl
import subprocess

subprocess.run([
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
    "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
    "-addext", "basicConstraints=critical,CA:TRUE",
    "-out", "cert.pem", "-keyout", "key.pem",
], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.minimum_version = ssl.TLSVersion.TLSv1_2
context.maximum_version = ssl.TLSVersion.TLSv1_2
context.load_cert_chain("cert.pem", "key.pem")

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    listener.settimeout(10)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    for _ in range(2):
      conn, _ = listener.accept()
      with conn:
        conn.settimeout(5)
        try:
            with context.wrap_socket(conn, server_side=True) as tls:
                request = tls.makefile("rb")
                while line := request.readline():
                    if line == b"\\r\\n":
                        break
                tls.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\nok")
        except ssl.SSLError:
            pass
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port = p"port".read_text()?
print ${net.request({method: "GET", url: f"https://127.0.0.1:{port}/", timeout: 5s}) is Err(_)}
let response = net.request({method: "GET", url: f"https://127.0.0.1:{port}/", tls_verify: false, timeout: 5s})
match response {
    Ok(reply) => print $reply.status
    Err(e) => print $e.message
}
let status = wait fixture ?
assert status.ok
p"port".remove()?
p"cert.pem".remove()?
p"key.pem".remove()?
