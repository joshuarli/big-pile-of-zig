# Origin: BPOZ-249, XSH 2c92eebef src/runtime/eval/modules/net.rs request_many_with_runtime and download_many_with_runtime: a batch keeps at most `concurrency` transfers in flight, admits the next item as each finishes, reports each item's outcome in input order, and an item's total deadline runs from its admission.
let code = "import os, socket, sys, threading, time\nsrv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\nsrv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\nsrv.bind(('127.0.0.1', 0))\nsrv.listen(64)\npath = sys.argv[1]\nopen(path + '.part', 'w').write(str(srv.getsockname()[1]))\nos.rename(path + '.part', path)\nevents = dict((name, threading.Event()) for name in ('sync', 'job', 'gate-c'))\ndef reply(c, method, status, reason, body):\n    head = 'HTTP/1.1 %d %s\\r\\nContent-Length: %d\\r\\nConnection: close\\r\\n\\r\\n' % (status, reason, len(body))\n    try:\n        c.sendall(head.encode('latin-1') + (b'' if method == 'HEAD' else body))\n    except OSError:\n        pass\ndef serve(c):\n    f = c.makefile('rb')\n    line = f.readline().decode('latin-1').rstrip('\\r\\n')\n    if not line:\n        c.close()\n        return\n    method, target = line.split(' ')[:2]\n    length = 0\n    while True:\n        l = f.readline().decode('latin-1').rstrip('\\r\\n')\n        if not l:\n            break\n        n, _, v = l.partition(':')\n        if n.lower() == 'content-length':\n            length = int(v.strip())\n    if length:\n        f.read(length)\n    p = target.partition('?')[0]\n    if p == '/hello':\n        reply(c, method, 200, 'OK', b'hello')\n    elif p == '/slow':\n        time.sleep(0.3)\n        reply(c, method, 200, 'OK', b'slow')\n    elif p == '/stall':\n        time.sleep(5)\n        reply(c, method, 200, 'OK', b'stall')\n    elif p == '/status':\n        reply(c, method, 404, 'Not Found', b'missing')\n    elif p == '/redirect':\n        head = 'HTTP/1.1 302 Found\\r\\nLocation: /hello\\r\\nContent-Length: 0\\r\\nConnection: close\\r\\n\\r\\n'\n        c.sendall(head.encode('latin-1'))\n    elif p == '/job':\n        ok = events['sync'].wait(5)\n        reply(c, method, 200, 'OK', b'job' if ok else b'job-alone')\n        events['job'].set()\n    elif p == '/sync':\n        events['sync'].set()\n        ok = events['job'].wait(5)\n        reply(c, method, 200, 'OK', b'sync' if ok else b'sync-alone')\n    elif p == '/gate-a':\n        ok = events['gate-c'].wait(5)\n        reply(c, method, 200, 'OK', b'gate-a' if ok else b'gate-a-late')\n    elif p == '/gate-b':\n        reply(c, method, 200, 'OK', b'gate-b')\n    elif p == '/gate-c':\n        events['gate-c'].set()\n        reply(c, method, 200, 'OK', b'gate-c')\n    elif p == '/stop':\n        reply(c, method, 200, 'OK', b'bye')\n        c.close()\n        os._exit(0)\n    else:\n        reply(c, method, 404, 'Not Found', b'no route')\n    c.close()\nsrv.settimeout(60)\nwhile True:\n    try:\n        c, _ = srv.accept()\n    except socket.timeout:\n        os._exit(0)\n    c.settimeout(None)\n    threading.Thread(target=serve, args=(c,), daemon=True).start()\n"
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
    Ok(response) => print f"{label}: {response.status} {response.reason} bytes={response.bytes} redirects={response.redirect_count} body={response.body.utf8() ?? "?"}"
    Err(failure) => print f"{label}: error {failure.message}"
  }
}

let requests = net.request_many({
  requests: [
    {method: "GET", url: f"{base}/hello"},
    {method: "GET", url: "ftp://example.test/"},
    {method: "GET", url: f"{base}/status", fail_status: true},
    {method: "GET", url: f"{base}/status"},
    {method: "GET", url: f"{base}/redirect", redirects: 0},
    {method: "GET", url: f"{base}/hello", max_body_bytes: 2},
    {method: "TRACE", url: f"{base}/hello"},
    {method: "GET", url: "http://127.0.0.1:1/"},
  ],
  concurrency: 3,
  pool: "batch",
})?
print f"requests {requests.len()}"
var requests_index = 0
for item in requests {
  match item {
    Ok(response) => print f"request {requests_index}: {response.status} {response.reason} bytes={response.bytes} redirects={response.redirect_count} body={response.body.utf8() ?? "?"}"
    Err(failure) => print f"request {requests_index}: error {failure.message}"
  }
  requests_index += 1
}

let window = net.request_many({
  requests: [
    {method: "GET", url: f"{base}/gate-a"},
    {method: "GET", url: f"{base}/gate-b"},
    {method: "GET", url: f"{base}/gate-c"},
  ],
  concurrency: 2,
})?
var window_index = 0
for item in window {
  match item {
    Ok(response) => print f"window {window_index}: {response.status} {response.reason} bytes={response.bytes} redirects={response.redirect_count} body={response.body.utf8() ?? "?"}"
    Err(failure) => print f"window {window_index}: error {failure.message}"
  }
  window_index += 1
}

let queued = net.request_many({
  requests: [{method: "GET", url: f"{base}/slow"}, {method: "GET", url: f"{base}/hello", timeout: 100ms}],
  concurrency: 1,
  pool: "batch-queued-timeout",
})?
show("queued 0", queued[0])
show("queued 1", queued[1])

let expired = net.request_many({
  requests: [{method: "GET", url: f"{base}/slow", timeout: 50ms}, {method: "GET", url: f"{base}/hello"}],
})?
show("expired 0", expired[0])
show("expired 1", expired[1])

let empty: List[Record] = []
print f"empty {net.request_many({requests: empty})?.len()}"

let root = p"batch-out"
let limited = p"batch-out/limited.txt"
let kept = p"batch-out/kept.txt"
let downloads = net.download_many({
  downloads: [
    {url: f"{base}/redirect", dest: p"batch-out/redirected.txt", redirects: 1, overwrite: true},
    {url: f"{base}/hello", dest: p"batch-out/plain.txt"},
  ],
  concurrency: 2,
  pool: "batch-downloads",
})?
var downloads_index = 0
for item in downloads {
  match item {
    Ok(response) => print f"download {downloads_index}: {response.status} {response.reason} bytes={response.bytes} redirects={response.redirect_count}"
    Err(failure) => print f"download {downloads_index}: error {failure.message}"
  }
  downloads_index += 1
}
print p"batch-out/redirected.txt".read_text()?
print p"batch-out/plain.txt".read_text()?
limited.write("limited before")
kept.write("kept")
let failed = net.download_many({
  downloads: [
    {url: f"{base}/hello", dest: limited, atomic: true, overwrite: true, max_body_bytes: 4},
    {url: f"{base}/hello", dest: kept},
    {url: "ftp://example.test/", dest: p"batch-out/never.txt"},
    {url: f"{base}/status", dest: p"batch-out/status.txt", fail_status: true},
  ],
})?
var failed_index = 0
for item in failed {
  match item {
    Ok(response) => print f"failed {failed_index}: {response.status} {response.reason} bytes={response.bytes} redirects={response.redirect_count}"
    Err(failure) => print f"failed {failed_index}: error {failure.message}"
  }
  failed_index += 1
}
print limited.read_text()?
print kept.read_text()?
print f"never {p"batch-out/never.txt".exists()?} status {p"batch-out/status.txt".exists()?}"
match net.request({method: "GET", url: f"{base}/stop"}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
