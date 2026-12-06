let code = "import os, socket, sys, threading, time\nsrv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\nsrv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\nsrv.bind(('127.0.0.1', 0))\nsrv.listen(32)\npath = sys.argv[1]\nopen(path + '.part', 'w').write(str(srv.getsockname()[1]))\nos.rename(path + '.part', path)\ndef reply(c, method, status, reason, headers, body):\n    head = 'HTTP/1.1 %d %s\\r\\n' % (status, reason)\n    for h in headers:\n        head += h + '\\r\\n'\n    if not any(h.lower().startswith(('content-length:', 'transfer-encoding:')) for h in headers):\n        head += 'Content-Length: %d\\r\\n' % len(body)\n    head += 'Connection: close\\r\\n\\r\\n'\n    c.sendall(head.encode('latin-1') + (b'' if method == 'HEAD' else body))\ndef serve(c):\n    f = c.makefile('rb')\n    line = f.readline().decode('latin-1').rstrip('\\r\\n')\n    if not line:\n        c.close()\n        return\n    method, target = line.split(' ')[:2]\n    headers = []\n    length = 0\n    while True:\n        l = f.readline().decode('latin-1').rstrip('\\r\\n')\n        if not l:\n            break\n        headers.append(l)\n        n, _, v = l.partition(':')\n        if n.lower() == 'content-length':\n            length = int(v.strip())\n    body = f.read(length) if length else b''\n    p, _, q = target.partition('?')\n    if p == '/echo':\n        reply(c, method, 200, 'OK', [], ('%s %s\\n' % (method, target) + ''.join(h + '\\n' for h in headers) + '--\\n').encode('latin-1') + body)\n    elif p.startswith('/status/'):\n        n = int(p[8:])\n        reply(c, method, n, 'Whatever', [], b'status %d\\n' % n)\n    elif p.startswith('/redir/'):\n        n = int(p[7:])\n        if n > 0:\n            reply(c, method, 302, 'Found', ['Location: /redir/%d' % (n - 1)], b'moved\\n')\n        else:\n            reply(c, method, 200, 'OK', [], b'arrived\\n')\n    elif p.startswith('/moved/'):\n        reply(c, method, int(p[7:]), 'Redirect', ['Location: /echo'], b'moved\\n')\n    elif p == '/to':\n        reply(c, method, 302, 'Found', ['Location: ' + q[2:]], b'moved\\n')\n    elif p == '/bare-redirect':\n        reply(c, method, 302, 'Found', [], b'no location\\n')\n    elif p == '/slow':\n        time.sleep(1.5)\n        reply(c, method, 200, 'OK', [], b'late\\n')\n    elif p == '/drop':\n        pass\n    elif p == '/headers':\n        reply(c, method, 200, 'OK', ['X-FIXTURE: Yes', 'set-cookie: a=b', 'x-other: 1', 'Set-Cookie: c=d', 'x-www-thing: v', 'X-Bin: caf\\xe9'], b'h\\n')\n    elif p == '/chunked':\n        reply(c, method, 200, 'OK', ['Transfer-Encoding: chunked'], b'5\\r\\nhello\\r\\n6\\r\\n world\\r\\n0\\r\\n\\r\\n')\n    elif p.startswith('/bytes/'):\n        reply(c, method, 200, 'OK', [], b'x' * int(p[7:]))\n    elif p == '/short':\n        c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 20\\r\\n\\r\\nshort')\n    elif p == '/garbage':\n        c.sendall(b'NOT HTTP AT ALL\\r\\n\\r\\n')\n    elif p == '/stop':\n        reply(c, method, 200, 'OK', [], b'bye\\n')\n        c.close()\n        os._exit(0)\n    else:\n        reply(c, method, 404, 'Not Found', [], ('no route %s\\n' % p).encode())\n    c.close()\nsrv.settimeout(60)\nwhile True:\n    try:\n        c, _ = srv.accept()\n    except socket.timeout:\n        os._exit(0)\n    c.settimeout(None)\n    threading.Thread(target=serve, args=(c,), daemon=True).start()\n"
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
pure clean(text: Str, port: Str) -> Str {
  text.replace(port, with: "PORT")
}
match net.download({url: f"{base}/bytes/5", dest: p"out/a.bin"}) {
  Ok(response) => {
    print f"plain: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"plain: error {failure.message}"
}
print f"out/a.bin: {p"out/a.bin".read_text()?}"
print "after plain:"
let listing = run.text ls -A out ?
print $listing
match net.download({url: f"{base}/bytes/5", dest: p"out/a.bin"}) {
  Ok(response) => {
    print f"exists: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"exists: error {failure.message}"
}
match net.download({url: f"{base}/bytes/3", dest: p"out/a.bin", overwrite: true}) {
  Ok(response) => {
    print f"overwrite: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"overwrite: error {failure.message}"
}
print f"out/a.bin: {p"out/a.bin".read_text()?}"
match net.download({url: f"{base}/redir/1", dest: p"out/deep/er/b.txt"}) {
  Ok(response) => {
    print f"nested: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"nested: error {failure.message}"
}
print f"out/deep/er/b.txt: {p"out/deep/er/b.txt".read_text()?}"
match net.download({url: f"{base}/status/404", dest: p"out/c.txt", fail_status: true}) {
  Ok(response) => {
    print f"status: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"status: error {failure.message}"
}
print f"out/c.txt exists: {p"out/c.txt".exists()?}"
match net.download({url: f"{base}/status/404", dest: p"out/d.txt"}) {
  Ok(response) => {
    print f"status-kept: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"status-kept: error {failure.message}"
}
print f"out/d.txt: {p"out/d.txt".read_text()?}"
match net.download({url: f"{base}/bytes/100", dest: p"out/e.txt", max_body_bytes: 10}) {
  Ok(response) => {
    print f"limit: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"limit: error {failure.message}"
}
print f"out/e.txt exists: {p"out/e.txt".exists()?}"
match net.download({url: f"{base}/bytes/100", dest: p"out/f.txt", max_body_bytes: 10, atomic: false}) {
  Ok(response) => {
    print f"limit-direct: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"limit-direct: error {failure.message}"
}
print f"out/f.txt exists: {p"out/f.txt".exists()?}"
match net.download({url: f"{base}/short", dest: p"out/g.txt"}) {
  Ok(response) => {
    print f"short: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"short: error {failure.message}"
}
print f"out/g.txt exists: {p"out/g.txt".exists()?}"
match net.download({url: f"{base}/bytes/4", dest: p"out/h.txt", atomic: false}) {
  Ok(response) => {
    print f"direct: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"direct: error {failure.message}"
}
print f"out/h.txt: {p"out/h.txt".read_text()?}"
match net.download({url: f"{base}/bytes/4", dest: p"out/h.txt", atomic: false}) {
  Ok(response) => {
    print f"direct-exists: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"direct-exists: error {failure.message}"
}
match net.download({url: f"{base}/bytes/2", dest: p"out/h.txt", atomic: false, overwrite: true}) {
  Ok(response) => {
    print f"direct-overwrite: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"direct-overwrite: error {failure.message}"
}
print f"out/h.txt: {p"out/h.txt".read_text()?}"
match net.download({url: "http://127.0.0.1:1/", dest: p"out/i.txt"}) {
  Ok(response) => {
    print f"refused: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"refused: error {failure.message}"
}
match net.download({url: "ftp://x/", dest: p"out/j.txt"}) {
  Ok(response) => {
    print f"bad-url: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"bad-url: error {failure.message}"
}
match net.download({url: f"{base}/headers", dest: p"out/k.txt"}) {
  Ok(response) => {
    print f"headers: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"headers: error {failure.message}"
}
match net.download({url: f"{base}/bytes/1", dest: p"out/a.bin/x"}) {
  Ok(response) => {
    print f"parent-file: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"parent-file: error {failure.message}"
}
match net.download({url: f"{base}/bytes/1", dest: p"out/deep", overwrite: true}) {
  Ok(response) => {
    print f"dest-dir: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"dest-dir: error {failure.message}"
}
print "final:"
let final_listing = run.text ls -A out ?
print $final_listing
p"up.txt".write_atomic("upload body")?
match net.upload({url: f"{base}/echo", source: p"up.txt"}) {
  Ok(response) => {
    print f"upload: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload: error {failure.message}"
}
match net.upload({url: f"{base}/echo", source: p"up.txt", method: "POST", headers: [{name: "X-A", value: "1"}]}) {
  Ok(response) => {
    print f"upload-post: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-post: error {failure.message}"
}
match net.upload({url: f"{base}/echo", source: p"up.txt", method: "GET"}) {
  Ok(response) => {
    print f"upload-get: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-get: error {failure.message}"
}
match net.upload({url: f"{base}/echo", source: p"nope.txt"}) {
  Ok(response) => {
    print f"upload-missing: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-missing: error {failure.message}"
}
match net.upload({url: f"{base}/echo", source: p"out"}) {
  Ok(response) => {
    print f"upload-dir: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-dir: error {failure.message}"
}
match net.upload({url: f"{base}/moved/302", source: p"up.txt", method: "POST"}) {
  Ok(response) => {
    print f"upload-redirect: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-redirect: error {failure.message}"
}
match net.upload({url: f"{base}/moved/307", source: p"up.txt", method: "POST"}) {
  Ok(response) => {
    print f"upload-307: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-307: error {failure.message}"
}
match net.upload({url: f"{base}/bytes/100", source: p"up.txt", max_body_bytes: 10}) {
  Ok(response) => {
    print f"upload-limit: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
    for header in response.headers { print f"  {header.name}: {header.value}" }
  }
  Err(failure) => print f"upload-limit: error {failure.message}"
}
match net.request({method: "GET", url: f"{base}/stop"}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
