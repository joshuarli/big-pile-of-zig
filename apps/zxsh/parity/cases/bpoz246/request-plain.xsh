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

show("get", port, net.request({method: "GET", url: f"{base}/echo?a=1#frag", headers: [{name: "x-one", value: "1"}, {name: "Accept", value: "*/*"}, {name: "X-ONE", value: "2"}]}))
show("post", port, net.request({method: "POST", url: f"{base}/echo", body_text: "hello"}))
show("post-empty", port, net.request({method: "POST", url: f"{base}/echo"}))
show("put-bytes", port, net.request({method: "PUT", url: f"{base}/echo", body: b"abc"}))
show("head", port, net.request({method: "HEAD", url: f"{base}/echo"}))
show("status", port, net.request({method: "GET", url: f"{base}/status/500"}))
show("status-fail", port, net.request({method: "GET", url: f"{base}/status/500", fail_status: true}))
show("status-599", port, net.request({method: "GET", url: f"{base}/status/599"}))
show("headers", port, net.request({method: "GET", url: f"{base}/headers"}))
show("chunked", port, net.request({method: "GET", url: f"{base}/chunked"}))
show("limit", port, net.request({method: "GET", url: f"{base}/bytes/100", max_body_bytes: 10}))
show("short", port, net.request({method: "GET", url: f"{base}/short"}))
show("garbage", port, net.request({method: "GET", url: f"{base}/garbage"}))
show("slow", port, net.request({method: "GET", url: f"{base}/slow", timeout: 200ms}))
show("drop", port, net.request({method: "GET", url: f"{base}/drop"}))
show("scheme", port, net.request({method: "GET", url: "ftp://x/"}))
show("noscheme", port, net.request({method: "GET", url: "localhost/"}))
show("nohost", port, net.request({method: "GET", url: "http:///x"}))
show("port", port, net.request({method: "GET", url: "http://127.0.0.1:99999/"}))
show("portchar", port, net.request({method: "GET", url: "http://127.0.0.1:x/"}))
show("method", port, net.request({method: "TRACE", url: f"{base}/echo"}))
show("hdr", port, net.request({method: "GET", url: f"{base}/echo", headers: [{name: "", value: "x"}]}))
show("hdr2", port, net.request({method: "GET", url: f"{base}/echo", headers: [{name: "a b", value: "x"}]}))
show("refused", port, net.request({method: "GET", url: "http://127.0.0.1:1/"}))
show("host", port, net.request({method: "GET", url: f"{base}/echo", headers: [{name: "Accept", value: "x"}, {name: "host", value: "example.test"}]}))
match net.request({method: "GET", url: f"{base}/stop"}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
