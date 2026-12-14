# Origin: XSH 065c8f988 crates/xsh-net/src/lib.rs h12_collect_response and src/runtime/eval/modules/net.rs net_request_from_record: with truncate_body: true a body over max_body_bytes is cut at the limit and the response reports truncated: true; a body of exactly the limit is not truncated, and net.download does not read truncate_body.
let code = "import os, socket, sys\nsrv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\nsrv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\nsrv.bind(('127.0.0.1', 0))\nsrv.listen(16)\npath = sys.argv[1]\nopen(path + '.part', 'w').write(str(srv.getsockname()[1]))\nos.rename(path + '.part', path)\nsrv.settimeout(60)\nwhile True:\n    try:\n        c, _ = srv.accept()\n    except socket.timeout:\n        os._exit(0)\n    f = c.makefile('rb')\n    line = f.readline().decode('latin-1')\n    while f.readline() not in (b'\\r\\n', b'\\n', b''):\n        pass\n    target = line.split(' ')[1] if ' ' in line else '/'\n    body = b'x' * int(target.rsplit('/', 1)[1]) if target.startswith('/bytes/') else b'bye'\n    try:\n        c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: %d\\r\\nConnection: close\\r\\n\\r\\n' % len(body) + body)\n    except OSError:\n        pass\n    c.close()\n    if target == '/stop':\n        os._exit(0)\n"
let port_file = p"http-fixture-port"
let fixture = spawn run /usr/bin/python3 -I -c $code $port_file ?
var tries = 0
while !port_file.exists() and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let port = port_file.read_text()?
port_file.remove()?
let base = f"http://127.0.0.1:{port}"
proc show(label: Str, result: Result[NetResponse, Error]) [io] {
  match result {
    Ok(response) => print f"{label}: {response.status} bytes={response.bytes} body={response.body.len()} truncated={response.truncated}"
    Err(failure) => print f"{label}: error {failure.message}"
  }
}

show("cut", net.request({method: "GET", url: f"{base}/bytes/100", max_body_bytes: 10, truncate_body: true}))
show("exact", net.request({method: "GET", url: f"{base}/bytes/100", max_body_bytes: 100, truncate_body: true}))
show("off", net.request({method: "GET", url: f"{base}/bytes/100", max_body_bytes: 10, truncate_body: false}))
show("default", net.request({method: "GET", url: f"{base}/bytes/100", max_body_bytes: 10}))
let batch = net.request_many({requests: [{method: "GET", url: f"{base}/bytes/50", max_body_bytes: 20, truncate_body: true}, {method: "GET", url: f"{base}/bytes/5"}]})?
for item in batch { show("batch", item) }
match net.download({url: f"{base}/bytes/100", dest: p"download", overwrite: true, max_body_bytes: 10, truncate_body: true}) {
  Ok(response) => print f"download: {response.status} bytes={response.bytes}"
  Err(failure) => print f"download: error {failure.message}"
}
show("stop", net.request({method: "GET", url: f"{base}/stop"}))
let status = wait fixture ?
print f"fixture exited {status.ok}"
