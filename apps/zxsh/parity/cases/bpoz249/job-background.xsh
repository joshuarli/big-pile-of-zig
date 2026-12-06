# Origin: BPOZ-249, XSH 2c92eebef tests/runtime/modules.rs net_job_progresses_while_synchronous_request_waits and lowered_run/module_net.rs: a NetJob's transfer runs in the background, so it progresses while the evaluator waits in a synchronous request, and a job released or canceled while its transfer runs stops it.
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

let job = net.start({method: "GET", url: f"{base}/job"})?
let foreground = net.request({method: "GET", url: f"{base}/sync"})?
print f"foreground {foreground.body.utf8()?}"
print f"job {job.wait()?.body.utf8()?}"

let started = time.now()
let stalled = net.start({method: "GET", url: f"{base}/stall"})?
let alias = stalled
alias.cancel()?
test.error_kind(stalled.wait(), "net-job-not-live")?
{
  let _scoped = net.start({method: "GET", url: f"{base}/stall"})?
}
let timed = net.start({method: "GET", url: f"{base}/stall", timeout: 100ms})?
match timed.wait() {
  Ok(response) => print f"timed: {response.status}"
  Err(failure) => print f"timed: error {failure.message}"
}
let refused = net.start({method: "GET", url: "http://127.0.0.1:1/"})?
match refused.wait() {
  Ok(response) => print f"refused: {response.status}"
  Err(failure) => print f"refused: error {failure.message}"
}
let within_request = within 100ms {
  net.request({method: "GET", url: f"{base}/stall"})?.status
}
match within_request {
  Ok(status) => print f"within request: {status}"
  Err(failure) => print f"within request: timeout {failure is Timeout}"
}
let within_batch = within 100ms {
  net.request_many({requests: [{method: "GET", url: f"{base}/stall"}, {method: "GET", url: f"{base}/hello"}]})?.len()
}
match within_batch {
  Ok(count) => print f"within batch: {count}"
  Err(failure) => print f"within batch: timeout {failure is Timeout}"
}
let waited = net.start({method: "GET", url: f"{base}/stall"})?
let within_wait = within 100ms {
  waited.wait()?.status
}
match within_wait {
  Ok(status) => print f"within wait: {status}"
  Err(failure) => print f"within wait: timeout {failure is Timeout}"
}
test.error_kind(waited.cancel(), "net-job-not-live")?
print f"stopped early {time.now() - started < 4000}"
match net.request({method: "GET", url: f"{base}/stop"}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
