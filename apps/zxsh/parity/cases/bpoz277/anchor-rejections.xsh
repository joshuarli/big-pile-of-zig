let server_code = """
import http.server
import os
import ssl
import subprocess
import threading

def run(*args):
    subprocess.run(args, check=True, capture_output=True)

# 1. Self-signed CA:TRUE leaf (must be rejected even when given as ca_certificate)
run(
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
    "-subj", "/CN=127.0.0.1", "-addext", "basicConstraints=critical,CA:TRUE",
    "-addext", "subjectAltName=IP:127.0.0.1", "-addext", "extendedKeyUsage=serverAuth",
    "-keyout", "ca_leaf.key", "-out", "ca_leaf.pem",
)

# 2. Root CA (CA:TRUE)
run(
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
    "-subj", "/CN=Test Root", "-addext", "basicConstraints=critical,CA:TRUE",
    "-addext", "keyUsage=critical,keyCertSign,cRLSign",
    "-keyout", "root.key", "-out", "root.pem",
)

# 3a. Valid intermediate (CA:TRUE) -> leaf (CA:FALSE)
run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Good Inter", "-keyout", "good_inter.key", "-out", "good_inter.csr")
with open("good_inter.ext", "w") as f:
    f.write("basicConstraints=critical,CA:TRUE\\nkeyUsage=critical,keyCertSign\\n")
run("openssl", "x509", "-req", "-in", "good_inter.csr", "-CA", "root.pem", "-CAkey", "root.key", "-CAcreateserial", "-days", "2", "-extfile", "good_inter.ext", "-out", "good_inter.pem")

run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=127.0.0.1", "-keyout", "good_leaf.key", "-out", "good_leaf.csr")
with open("leaf.ext", "w") as f:
    f.write("basicConstraints=critical,CA:FALSE\\nsubjectAltName=IP:127.0.0.1\\nextendedKeyUsage=serverAuth\\n")
run("openssl", "x509", "-req", "-in", "good_leaf.csr", "-CA", "good_inter.pem", "-CAkey", "good_inter.key", "-CAcreateserial", "-days", "2", "-extfile", "leaf.ext", "-out", "good_leaf.pem")
with open("good_chain.pem", "wb") as out:
    out.write(open("good_leaf.pem", "rb").read())
    out.write(open("good_inter.pem", "rb").read())

# 3b. Bad intermediate (CA:FALSE) -> leaf (CA:FALSE)
run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Bad Inter", "-keyout", "bad_inter.key", "-out", "bad_inter.csr")
with open("bad_inter.ext", "w") as f:
    f.write("basicConstraints=critical,CA:FALSE\\n")
run("openssl", "x509", "-req", "-in", "bad_inter.csr", "-CA", "root.pem", "-CAkey", "root.key", "-CAcreateserial", "-days", "2", "-extfile", "bad_inter.ext", "-out", "bad_inter.pem")

run("openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=127.0.0.1", "-keyout", "bad_leaf.key", "-out", "bad_leaf.csr")
run("openssl", "x509", "-req", "-in", "bad_leaf.csr", "-CA", "bad_inter.pem", "-CAkey", "bad_inter.key", "-CAcreateserial", "-days", "2", "-extfile", "leaf.ext", "-out", "bad_leaf.pem")
with open("bad_chain.pem", "wb") as out:
    out.write(open("bad_leaf.pem", "rb").read())
    out.write(open("bad_inter.pem", "rb").read())

class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

def start_server(cert, key):
    server = http.server.HTTPServer(("127.0.0.1", 0), Peer)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    if os.environ.get("TLS12_ONLY"):
        context.maximum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.timeout = 10
    return server

s_ca_leaf = start_server("ca_leaf.pem", "ca_leaf.key")
s_bad_inter = start_server("bad_chain.pem", "bad_leaf.key")
s_good_chain = start_server("good_chain.pem", "good_leaf.key")

threads = [
    threading.Thread(target=s.handle_request)
    for s in (s_ca_leaf, s_bad_inter, s_good_chain)
]
for t in threads:
    t.start()

with open("ports.part", "w") as f:
    f.write(f"{s_ca_leaf.server_port} {s_bad_inter.server_port} {s_good_chain.server_port}")
os.rename("ports.part", "ports")

for t in threads:
    t.join()
for s in (s_ca_leaf, s_bad_inter, s_good_chain):
    s.server_close()
"""
let fixture = spawn run python3 -I -c $server_code ?
var tries = 0
while !p"ports".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let parts = p"ports".read_text()?.split(" ")
p"ports".remove()?
let p_ca_leaf = parts[0]
let p_bad_inter = parts[1]
let p_good_chain = parts[2]
print ${net.request({method: "GET", url: f"https://127.0.0.1:{p_ca_leaf}/", ca_certificate: p"ca_leaf.pem", timeout: 5s}) is Err(_)}
print ${net.request({method: "GET", url: f"https://127.0.0.1:{p_bad_inter}/", ca_certificate: p"root.pem", timeout: 5s}) is Err(_)}
print ${net.request({method: "GET", url: f"https://127.0.0.1:{p_good_chain}/", ca_certificate: p"root.pem", timeout: 5s}) is Ok(_)}
let status = wait fixture ?
assert status.ok
for name in [
    "ca_leaf.key", "ca_leaf.pem", "root.key", "root.pem", "root.srl",
    "good_inter.key", "good_inter.csr", "good_inter.ext", "good_inter.pem", "good_inter.srl",
    "good_leaf.key", "good_leaf.csr", "good_leaf.pem", "good_chain.pem",
    "bad_inter.key", "bad_inter.csr", "bad_inter.ext", "bad_inter.pem", "bad_inter.srl",
    "bad_leaf.key", "bad_leaf.csr", "bad_leaf.pem", "bad_chain.pem", "leaf.ext",
] {
    if Path(name).exists() { Path(name).remove()? }
}
