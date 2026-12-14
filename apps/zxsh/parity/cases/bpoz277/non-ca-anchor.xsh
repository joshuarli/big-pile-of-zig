let server_code = """
import http.server
import os
import ssl
import subprocess

subprocess.run([
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
    "-subj", "/CN=127.0.0.1", "-addext", "basicConstraints=critical,CA:FALSE",
    "-addext", "subjectAltName=IP:127.0.0.1", "-addext", "extendedKeyUsage=serverAuth",
    "-keyout", "leaf.key", "-out", "leaf.pem",
], check=True, capture_output=True)
subprocess.run([
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
    "-subj", "/CN=127.0.0.1", "-addext", "basicConstraints=critical,CA:FALSE",
    "-keyout", os.devnull, "-out", "other.pem",
], check=True, capture_output=True)

class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

with http.server.HTTPServer(("127.0.0.1", 0), Peer) as server:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    if os.environ.get("TLS12_ONLY"):
        context.maximum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain("leaf.pem", "leaf.key")
    os.unlink("leaf.key")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    with open("port.part", "w") as port:
        port.write(str(server.server_port))
    os.rename("port.part", "port")
    server.timeout = 10
    for request in range(3):
        server.handle_request()
"""
let fixture = spawn run python3 -I -c $server_code ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port = p"port".read_text()?
p"port".remove()?
let url = f"https://127.0.0.1:{port}/"
print ${net.request({method: "GET", url: url}) is Err(_)}
print ${net.request({method: "GET", url: url, ca_certificate: p"other.pem"}) is Err(_)}
print ${net.request({method: "GET", url: url, ca_certificate: p"leaf.pem"}) is Ok(_)}
let status = wait fixture ?
assert status.ok
let initial = p"leaf.pem".read_bytes()?
p"leaf.pem".write(p"other.pem".read_bytes()?)?
let changed = net.request({method: "GET", url: url, ca_certificate: p"leaf.pem"})
if let Err(e) = changed { print $e.message }
p"leaf.pem".write(initial)?
let restored = net.request({method: "GET", url: url, ca_certificate: p"leaf.pem"})
if let Err(e) = restored { print $e.message }
p"leaf.pem".remove()?
p"other.pem".remove()?
