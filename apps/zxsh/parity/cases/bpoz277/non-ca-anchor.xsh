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

class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

with http.server.HTTPServer(("127.0.0.1", 0), Peer) as server:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain("leaf.pem", "leaf.key")
    os.unlink("leaf.key")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    with open("port.part", "w") as port:
        port.write(str(server.server_port))
    os.rename("port.part", "port")
    server.timeout = 10
    for request in range(2):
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
print ${net.request({method: "GET", url: url, ca_certificate: p"leaf.pem"}) is Ok(_)}
let status = wait fixture ?
assert status.ok
p"leaf.pem".remove()?
