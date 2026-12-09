let code = "import os, socket, struct, sys\ns = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)\ns.bind(('127.0.0.1', 0))\ns.settimeout(30)\npath = sys.argv[1]\nopen(path + '.part', 'w').write(str(s.getsockname()[1]))\nos.rename(path + '.part', path)\ndef rr(owner, rtype, ttl, data):\n    return owner + struct.pack('>HHIH', rtype, 1, ttl, len(data)) + data\nwhile True:\n    data, peer = s.recvfrom(2048)\n    i = 12\n    labels = []\n    while data[i]:\n        labels.append(data[i + 1:i + 1 + data[i]])\n        i += 1 + data[i]\n    qtype = struct.unpack('>H', data[i + 1:i + 3])[0]\n    question = data[12:i + 5]\n    first = labels[0].lower()\n    ident = data[:2]\n    flags = 0x8180\n    answers = []\n    a = bytes([192, 0, 2, 10])\n    aaaa = bytes.fromhex('20010db8000000000000000000000042')\n    ptr = b'\\xc0\\x0c'\n    if first == b'silent':\n        continue\n    if first == b'fixture' or first == b'mixed':\n        answers = [rr(ptr, 1, 60, a)] if qtype == 1 else [rr(ptr, 28, 60, aaaa)]\n    elif first == b'multi':\n        alias = b'\\x04edge\\x04test\\x00'\n        answers = [rr(ptr, 5, 30, alias), rr(alias, 1, 300, a), rr(alias, 1, 300, bytes([192, 0, 2, 11])), rr(ptr, 28, 5, aaaa)]\n    elif first == b'root':\n        answers = [rr(b'\\x00', 1, 7, a)]\n    elif first == b'other':\n        answers = [rr(ptr, 28, 60, aaaa), rr(ptr, 1, 60, a)[:2] + struct.pack('>HHIH', 1, 3, 60, 4) + a] if qtype == 1 else []\n    elif first in (b'nx', b'stop'):\n        flags = 0x8183\n    elif first == b'fail':\n        flags = 0x8182\n    elif first == b'refused':\n        flags = 0x8185\n    elif first == b'trunc':\n        flags = 0x8380\n    elif first == b'badid':\n        ident = bytes([ident[0] ^ 0xff, ident[1]])\n    elif first == b'notresp':\n        flags = 0x0100\n    elif first == b'mismatch':\n        question = b'\\x05wrong' + question[1 + question[0]:]\n    reply = ident + struct.pack('>HHHHH', flags, 1, len(answers), 0, 0) + question + b''.join(answers)\n    s.sendto(reply, peer)\n    if first == b'stop':\n        break"
let port_file = p"dns-fixture-port"
let fixture = spawn run /usr/bin/python3 -I -c $code $port_file ?
var tries = 0
while !port_file.exists() and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let port = port_file.read_text()?
port_file.remove()?
let server = f"127.0.0.1:{port}"
match dns.lookup("fixture.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"a: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"a: {failure.message}"
}
match dns.lookup("fixture.test", "aaaa", server, 1s) {
  Ok(items) => { for item in items { print f"aaaa: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"aaaa: {failure.message}"
}
match dns.lookup(name: "fixture.test.", record: "A", server: server, timeout: 1s) {
  Ok(items) => { for item in items { print f"named: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"named: {failure.message}"
}
match dns.lookup("Mixed.Test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"mixed: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"mixed: {failure.message}"
}
match dns.lookup("multi.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"multi: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"multi: {failure.message}"
}
match dns.lookup("root.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"root: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"root: {failure.message}"
}
match dns.lookup("other.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"other: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"other: {failure.message}"
}
match dns.lookup("nx.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"nx: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"nx: {failure.message}"
}
match dns.lookup("fail.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"fail: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"fail: {failure.message}"
}
match dns.lookup("refused.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"refused: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"refused: {failure.message}"
}
match dns.lookup("trunc.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"trunc: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"trunc: {failure.message}"
}
match dns.lookup("badid.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"badid: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"badid: {failure.message}"
}
match dns.lookup("notresp.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"notresp: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"notresp: {failure.message}"
}
match dns.lookup("mismatch.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"mismatch: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"mismatch: {failure.message}"
}
match dns.lookup("silent.test", "A", server, 200ms) {
  Ok(items) => { for item in items { print f"silent: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"silent: {failure.message}"
}
match dns.lookup("fixture.test", "A", server, 0ms) {
  Ok(items) => { for item in items { print f"zero: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"zero: {failure.message}"
}
match dns.lookup("a..test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"label: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"label: {failure.message}"
}
match dns.lookup("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"long: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"long: {failure.message}"
}
match dns.lookup("stop.test", "A", server, 1s) {
  Ok(items) => { for item in items { print f"stop: {item.name} {item.record} {item.value} {item.ttl}" } }
  Err(failure) => print f"stop: {failure.message}"
}
let status = wait fixture ?
print f"fixture exited {status.ok}"
