let code = "import os, socket, sys, threading, time\nsrv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\nsrv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\nsrv.bind(('127.0.0.1', 0))\nsrv.listen(32)\npath = sys.argv[1]\nopen(path + '.part', 'w').write(str(srv.getsockname()[1]))\nos.rename(path + '.part', path)\ndef reply(c, method, status, reason, headers, body):\n    head = 'HTTP/1.1 %d %s\\r\\n' % (status, reason)\n    for h in headers:\n        head += h + '\\r\\n'\n    if not any(h.lower().startswith(('content-length:', 'transfer-encoding:')) for h in headers):\n        head += 'Content-Length: %d\\r\\n' % len(body)\n    head += 'Connection: close\\r\\n\\r\\n'\n    c.sendall(head.encode('latin-1') + (b'' if method == 'HEAD' else body))\ndef serve(c):\n    f = c.makefile('rb')\n    line = f.readline().decode('latin-1').rstrip('\\r\\n')\n    if not line:\n        c.close()\n        return\n    method, target = line.split(' ')[:2]\n    headers = []\n    length = 0\n    while True:\n        l = f.readline().decode('latin-1').rstrip('\\r\\n')\n        if not l:\n            break\n        headers.append(l)\n        n, _, v = l.partition(':')\n        if n.lower() == 'content-length':\n            length = int(v.strip())\n    body = f.read(length) if length else b''\n    p, _, q = target.partition('?')\n    if p == '/echo':\n        reply(c, method, 200, 'OK', [], ('%s %s\\n' % (method, target) + ''.join(h + '\\n' for h in headers) + '--\\n').encode('latin-1') + body)\n    elif p.startswith('/status/'):\n        n = int(p[8:])\n        reply(c, method, n, 'Whatever', [], b'status %d\\n' % n)\n    elif p.startswith('/redir/'):\n        n = int(p[7:])\n        if n > 0:\n            reply(c, method, 302, 'Found', ['Location: /redir/%d' % (n - 1)], b'moved\\n')\n        else:\n            reply(c, method, 200, 'OK', [], b'arrived\\n')\n    elif p.startswith('/moved/'):\n        reply(c, method, int(p[7:]), 'Redirect', ['Location: /echo'], b'moved\\n')\n    elif p == '/to':\n        reply(c, method, 302, 'Found', ['Location: ' + q[2:]], b'moved\\n')\n    elif p == '/bare-redirect':\n        reply(c, method, 302, 'Found', [], b'no location\\n')\n    elif p == '/slow':\n        time.sleep(1.5)\n        reply(c, method, 200, 'OK', [], b'late\\n')\n    elif p == '/stall-body':\n        c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 10\\r\\nConnection: close\\r\\n\\r\\nabc')\n        time.sleep(1.5)\n        c.sendall(b'defghij')\n    elif p == '/drop':\n        pass\n    elif p == '/headers':\n        reply(c, method, 200, 'OK', ['X-FIXTURE: Yes', 'set-cookie: a=b', 'x-other: 1', 'Set-Cookie: c=d', 'x-www-thing: v', 'X-Bin: caf\\xe9'], b'h\\n')\n    elif p == '/chunked':\n        reply(c, method, 200, 'OK', ['Transfer-Encoding: chunked'], b'5\\r\\nhello\\r\\n6\\r\\n world\\r\\n0\\r\\n\\r\\n')\n    elif p.startswith('/bytes/'):\n        reply(c, method, 200, 'OK', [], b'x' * int(p[7:]))\n    elif p == '/short':\n        c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 20\\r\\n\\r\\nshort')\n    elif p == '/garbage':\n        c.sendall(b'NOT HTTP AT ALL\\r\\n\\r\\n')\n    elif p == '/stop':\n        reply(c, method, 200, 'OK', [], b'bye\\n')\n        c.close()\n        os._exit(0)\n    else:\n        reply(c, method, 404, 'Not Found', [], ('no route %s\\n' % p).encode())\n    c.close()\nsrv.settimeout(60)\nwhile True:\n    try:\n        c, _ = srv.accept()\n    except socket.timeout:\n        os._exit(0)\n    c.settimeout(None)\n    threading.Thread(target=serve, args=(c,), daemon=True).start()\n"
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
pure kind(failure: Error) -> Str {
  match failure {
    NetError.Timeout => "Timeout"
    NetError.ConnectTimeout => "ConnectTimeout"
    else => "other"
  }
}
proc show(label: Str, port: Str, result: Result[NetResponse, Error]) {
  match result {
    Ok(response) => print f"{label}: {response.status} bytes={response.bytes}"
    Err(failure) => print f"{label}: {kind(failure)} {clean(failure.message, port)}"
  }
}
show("headers", port, net.request({method: "GET", url: f"{base}/slow", headers_timeout: 300ms}))
show("headers-after-total", port, net.request({method: "GET", url: f"{base}/slow", headers_timeout: 400ms, timeout: 300ms}))
show("headers-roomy", port, net.request({method: "GET", url: f"{base}/echo", headers_timeout: 5s}))
show("headers-then-body", port, net.request({method: "GET", url: f"{base}/stall-body", headers_timeout: 300ms}))
show("body-idle", port, net.request({method: "GET", url: f"{base}/stall-body", body_idle_timeout: 300ms}))
show("body-idle-after-total", port, net.request({method: "GET", url: f"{base}/stall-body", body_idle_timeout: 600ms, timeout: 400ms}))
match net.download({url: f"{base}/stall-body", dest: p"out.bin", body_idle_timeout: 300ms}) {
  Ok(response) => print f"body-idle-download: {response.status} bytes={response.bytes}"
  Err(failure) => print f"body-idle-download: {kind(failure)} {clean(failure.message, port)}"
}
print f"out.bin exists {p"out.bin".exists()?}"
show("idle-roomy", port, net.request({method: "GET", url: f"{base}/stall-body", body_idle_timeout: 5s}))
