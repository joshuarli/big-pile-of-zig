let server_code = """
import http.server
import os

class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        body = self.path[1:].encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Peer) as server:
    server.daemon_threads = False
    server.timeout = 10
    with open("port.part", "w") as port:
        port.write(str(server.server_port))
    os.rename("port.part", "port")
    for request in range(4):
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
let bodies = [1, 2, 3, 4] |> par-map(jobs: 4) { |n|
    let transfer = net.start({method: "GET", url: f"http://127.0.0.1:{port}/{n}"})?
    transfer.wait()?.body.utf8()?
}
assert bodies == ["1", "2", "3", "4"]
let status = wait fixture ?
assert status.ok
print "four requests completed"
