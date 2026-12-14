let code = "import http.server, sys\nclass Handler(http.server.BaseHTTPRequestHandler):\n    def do_GET(self):\n        if self.path == '/broken':\n            self.send_response(404, 'Asset never published')\n            self.send_header('Content-Length', '100')\n            self.end_headers()\n            return\n        self.send_response(500 if self.path == '/error' else 200)\n        self.send_header('Content-Length', '5')\n        self.end_headers()\n        self.wfile.write(b'hello')\n    def log_message(self, *args): pass\nwith http.server.HTTPServer(('127.0.0.1', 0), Handler) as server:\n    with open(sys.argv[1], 'w') as file: file.write(str(server.server_port))\n    for _ in range(5): server.handle_request()"
let port_file = p"port"
let fixture = spawn run /usr/bin/python3 -I -c $code $port_file ?
var tries = 0
while (!port_file.exists() or port_file.read_text()? == "") and tries < 500 {
  time.sleep(10ms)
  tries += 1
}
let base = f"http://127.0.0.1:{port_file.read_text()?}"
port_file.remove()?
let cut = net.request({method: "GET", url: base, max_body_bytes: 4, truncate_body: true})?
assert cut.truncated and cut.bytes == 4 and cut.body == b"hell"
let exact = net.request({method: "GET", url: base, max_body_bytes: 5, truncate_body: true})?
assert !exact.truncated and exact.bytes == 5
test.error_kind(net.request({method: "GET", url: base, max_body_bytes: 4}), "net-body-limit")?
test.error_kind(net.request({method: "GET", url: f"{base}/error", fail_status: true, max_body_bytes: 0}), "net-status")?
let dest = p"existing"
dest.write("untouched")?
match net.download({url: f"{base}/broken", dest: dest, overwrite: true, fail_status: true}) {
  Err(failure) => assert failure.message == "HTTP status 404 Asset never published"
  Ok(_) => assert false
}
assert dest.read_text()? == "untouched"
let status = wait fixture ?
assert status.ok
