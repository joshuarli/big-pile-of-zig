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

proc show(label: Str, port: Str, result: Result[NetResponse, Error]) [io] {
  match result {
    Ok(response) => {
      print f"{label}: {response.status} {response.reason} bytes={response.bytes} url={clean(response.url, port)} effective={clean(response.effective_url, port)} redirects={response.redirect_count}"
      for header in response.headers { print f"  {header.name}: {header.value}" }
      print f"  body={clean(response.body.utf8() ?? "<binary>", port)}"
    }
    Err(failure) => print f"{label}: error {failure.message}"
  }
}

let auth = [{name: "Authorization", value: "Bearer t"}, {name: "Cookie", value: "c=1"}, {name: "X-Keep", value: "k"}]
show("chain", port, net.request({method: "GET", url: f"{base}/redir/2"}))
show("too-many", port, net.request({method: "GET", url: f"{base}/redir/5", redirects: 2}))
show("too-many-return", port, net.request({method: "GET", url: f"{base}/redir/5", redirects: 2, redirect_limit: "return"}))
show("zero", port, net.request({method: "GET", url: f"{base}/redir/1", redirects: 0}))
show("bare", port, net.request({method: "GET", url: f"{base}/bare-redirect"}))
show("bare-return", port, net.request({method: "GET", url: f"{base}/bare-redirect", redirect_limit: "return"}))
show("post-302", port, net.request({method: "POST", url: f"{base}/moved/302", body_text: "data", headers: [{name: "Content-Type", value: "text/plain"}]}))
show("post-301", port, net.request({method: "POST", url: f"{base}/moved/301", body_text: "data"}))
show("post-303", port, net.request({method: "PUT", url: f"{base}/moved/303", body_text: "data"}))
show("post-307", port, net.request({method: "POST", url: f"{base}/moved/307", body_text: "data"}))
show("post-308", port, net.request({method: "PATCH", url: f"{base}/moved/308", body_text: "data"}))
show("head-303", port, net.request({method: "HEAD", url: f"{base}/moved/303"}))
show("same-origin", port, net.request({method: "GET", url: f"{base}/to?u=/echo", headers: auth}))
show("cross-origin", port, net.request({method: "GET", url: f"{base}/to?u=http://localhost:{port}/echo", headers: auth}))
show("relative", port, net.request({method: "GET", url: f"{base}/to?u=echo"}))
show("fail-after", port, net.request({method: "GET", url: f"{base}/to?u=/status/404", fail_status: true}))
show("fail-redirect", port, net.request({method: "GET", url: f"{base}/redir/3", redirects: 1, fail_status: true, redirect_limit: "return"}))
show("bad-location", port, net.request({method: "GET", url: f"{base}/to?u=ftp://x/y"}))
show("limit-redirect", port, net.request({method: "GET", url: f"{base}/to?u=/bytes/50", max_body_bytes: 10}))
match net.request({method: "GET", url: f"{base}/stop"}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
