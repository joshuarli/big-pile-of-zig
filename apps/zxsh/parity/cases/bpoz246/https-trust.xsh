let made = run.text mkdir -p tls ?
p"tls/ca.pem".write_atomic(r"""
-----BEGIN CERTIFICATE-----
MIIDATCCAemgAwIBAgIJAIa5QuNQcGJFMA0GCSqGSIb3DQEBCwUAMB4xHDAaBgNV
BAMME1hTSCBIVFRQIEZpeHR1cmUgQ0EwHhcNMjYxMjAxMTkyNzQyWhcNNDYxMTI2
MTkyNzQzWjAeMRwwGgYDVQQDDBNYU0ggSFRUUCBGaXh0dXJlIENBMIIBIjANBgkq
hkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqmFL3DX5W+JyKtxFyCaq6ylLMLaD9w6K
RxDrCuguv20ROCZo6UkpS7eErvgNUBXugwyF7TV3rnBoR9OwIG5mrNuRVUUBjwsL
Txi4X/cAej7E29IUaIHNHj8mw0XDCo/gzDSdZBPgv5vRhQeu56adKBCwZxQlTQUJ
bUInBBqXIMMwdc6tlHJADNJpNUj/b/3qBkR+58eK6HGAunWwFP+1n+9uPpAMVNNg
0Yzh6R8jPs4cI1cViFHapxmwcE+pJULq6Ned5LGJBGaddcC7/B7wIV2KaKqDh9MV
LZnPQJskfQXqdr1WD83Kh3brJr9Ek9CYQBCszQzlr+r/1tWr2RBTVwIDAQABo0Iw
QDAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAdBgNVHQ4EFgQUb65R
FabC9go2n1ZkcDNGUPyEm04wDQYJKoZIhvcNAQELBQADggEBAEvrTOZmq0JDlQEz
bD75TpRYAVFhxNKKPsmVYYzkF0JxBBd8ANpGxv/f57PHgBVAjZic7bbW94/GfgKj
4V88ix1ekL3pek/UhIOiM3EdCt85xUwRnN4WsvAD5Kvav8gNA3YJyaahZspq2v3p
amFJzKwb8ahPL2EIkagp0O1s5P4w3MO+fputfhCNTG13oLO4H4HCLteBN/NCUcF1
S8XQjmqiDx4OWcztxa/x/T/p4ZRantqTn3qxi9mo8klArHP28nLu2MtBUwQgpJa3
lNE7s0nZRRHJMRh2rCgpD7SYqNzWK3hekHdxv7Y+TOZi3DxckZWZwiqHWBKU95ev
BKWA+EY=
-----END CERTIFICATE-----
""")?
p"tls/leaf.pem".write_atomic(r"""
-----BEGIN CERTIFICATE-----
MIIDNzCCAh+gAwIBAgIJAMuk0Ni41RYwMA0GCSqGSIb3DQEBCwUAMB4xHDAaBgNV
BAMME1hTSCBIVFRQIEZpeHR1cmUgQ0EwHhcNMjYxMjAxMTkyNzQzWhcNNDYxMTI2
MTkyNzQzWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwggEiMA0GCSqGSIb3DQEBAQUA
A4IBDwAwggEKAoIBAQDZn2Mmmtmmlja7RsEWvhLCHwmnYz8To7EddRoZC0KSKBcS
ji/Opa+r6rbbnod3xv8BJ6YLbMpLmuL2rjzJhUesBmavKTMuKNEPSFxQKtLlE+wM
tIrxdWPmabiTX+qVvgTKNSoExHSNOPObxsiHUAnWQ2rotQ/LvXcL1dF2ABZ+xH+F
FO+IYsiK8nSJx+4ldfL3mmmfN71j47r5i3g8IW7LJTPnery/hnn73Y/1wv51C/8F
JiewbR6LU/uZEccsAPYdmWUYWnkyviGbcOeJOwfWUdP4y/3qWSW6oOBbxJMZAs/J
4CceHXe4UIdF48EfEZn6IBgNiaw/rnomUY2w2UcbAgMBAAGjgYEwfzAaBgNVHREE
EzARgglsb2NhbGhvc3SHBH8AAAEwDAYDVR0TAQH/BAIwADATBgNVHSUEDDAKBggr
BgEFBQcDATAdBgNVHQ4EFgQU7Ci9w6+FtAzYcc6Owp58LhWZOxUwHwYDVR0jBBgw
FoAUb65RFabC9go2n1ZkcDNGUPyEm04wDQYJKoZIhvcNAQELBQADggEBAGso3l7K
O02/XQUfsZPgpJhYqkL0cIo+OVwQ7VbwG1dqkFkdzNtjX9B4e72dMhSNWNRByTow
gLjR70IejjrlDKhb2j2ebsGQ6VFPeC3rqnU/fvCsxxLeh0UUCN95TrmmhOTky9Zb
lSjegJ/4Dg6G5ykTqNM7wQyvwGVeCaakAMjFf440Qu6KPf5s00y5aW3ibOwbclD6
gMHN25niYfMhf/jHxZgAbu02OnP0qavudMdPG7R8r5tJbxSzZFo3DgnOU0awfVWh
KZ8yTDe7mnCVhUC3yM53sn6+AwWESXUl/xABqD2CGI2DLYAqLgt+W+V4/007GHUu
UfGeCieGjrJVuAw=
-----END CERTIFICATE-----
""")?
p"tls/leaf.key".write_atomic(r"""
-----BEGIN PRIVATE KEY-----
MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQDZn2Mmmtmmlja7
RsEWvhLCHwmnYz8To7EddRoZC0KSKBcSji/Opa+r6rbbnod3xv8BJ6YLbMpLmuL2
rjzJhUesBmavKTMuKNEPSFxQKtLlE+wMtIrxdWPmabiTX+qVvgTKNSoExHSNOPOb
xsiHUAnWQ2rotQ/LvXcL1dF2ABZ+xH+FFO+IYsiK8nSJx+4ldfL3mmmfN71j47r5
i3g8IW7LJTPnery/hnn73Y/1wv51C/8FJiewbR6LU/uZEccsAPYdmWUYWnkyviGb
cOeJOwfWUdP4y/3qWSW6oOBbxJMZAs/J4CceHXe4UIdF48EfEZn6IBgNiaw/rnom
UY2w2UcbAgMBAAECggEATiWsRzqoGegrM0kPIYmT1t2qa8954SWQ/pEElCW0/CMl
VeZ1SHG7CbM5gtgEsYBmJhYEzGl+o3O1OPwMnBkeSanqyc+zr0m8+Q31CFy4asai
p1VV56tN+nnQbCuvY6JeufYpZpjdebEP2cqiS+T0A1smUvZh+7nHvBpGI2eYrGBe
BtgFpbU/fQrGCoDV0ef3vot3Eem5JFGPxS7skarxBHo52Glg3PQq7uYXC1EemhCF
QUyJnenq311IXXAV867CjCmtfJNF+VpZ9soC/vp3sq7sxFJlysg88uhZL07ZZb0n
UTK+RH81wHPer5DZDhIAAIYjJNoHG60/NPZZ1yaV8QKBgQDz0PEpDER8ucFpKgLw
gUJj5gDzpF6sfST9fWl9Kbd4uVzu+rf8lcbS8VJ9noRMMnkvpcp4Tks+X46jWN/Q
S2SMNpimcf+iYmf7z9qHUPA0VkeSl44ExzZliOtEF6dZY7BghaFoN/VeQozIwst8
P29djEKp9JwWx31sQbUsyz9YzQKBgQDkf1wYfDemffOB4rU232xCF1+SrrdEkiEY
1EeOPkHQe1l2sfEOBfiRGYsoxwYykAiU1GgIS1DLVjb0zB+QzUi9EIg+T1LTt7oq
kbISwjU3IQagzw1vUs1iU87u4F0XuCqAV01vyBiKl/gCyazw7gvcBhEU9AoQBdx6
4xe/JfM/hwKBgQC/pYsKUuQ6jeBjg2xQE6pVz+MLoDXyq2O6BSw3/+SBdmKATn70
gd6IzLuklkczhbEQLOdbbV9jpcT+zMsQdVKRjBCtNIpV37gQjS8ekhZdbTxRE+PE
CbrOULNtEJKwhtWK6T8YJnQuJW14GPXNsicdhzSXVviiRyhlQbjhftlKOQKBgQDZ
aCSkV2xLyYMrjh2FvEcxCzQwSHSvlapQCYqb2LieOP8CZIRLJ3s98+PoRJWs/kZr
9T2WxrJ1Be78NEvEZs5StawsPSU9tI45eq7IEmi3r4Cy+M57oXkxmTRHLMrmiqBF
xMs1FFnlZHrhjCo0gwpdqpgOK7R3UlxZwEET6nPreQKBgBVQNdm6/IpYh/4GqnBk
16NE9mvWQYCgODR1o0uiBSwy2ku55F573D0q2fZRVECDl+qZLPpqzD29o2Lr2RsW
tDGrhsAMoJX5m6pE83xTs+JSmQUGYB8yP+ca0l+JUhgXrk+Ia1ptrDLI/uG+Lfyz
n0GWMxIFPjPAkkkOEdD2pGET
-----END PRIVATE KEY-----
""")?
let fixture_dir = "tls"
let tls_code = "import os, ssl, socket, sys, threading\nroot = sys.argv[2]\nctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)\nctx.load_cert_chain(root + '/leaf.pem', root + '/leaf.key')\nsrv = socket.socket()\nsrv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\nsrv.bind(('127.0.0.1', 0))\nsrv.listen(16)\nplain = socket.socket()\nplain.bind(('127.0.0.1', 0))\nplain.listen(16)\npath = sys.argv[1]\nopen(path + '.part', 'w').write('%d %d' % (srv.getsockname()[1], plain.getsockname()[1]))\nos.rename(path + '.part', path)\ndef tls_serve(c):\n    try:\n        s = ctx.wrap_socket(c, server_side=True)\n        f = s.makefile('rb')\n        line = f.readline()\n        while f.readline() not in (b'\\r\\n', b''):\n            pass\n        if line.startswith(b'GET /stop'):\n            s.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 4\\r\\nConnection: close\\r\\n\\r\\nbye\\n')\n            s.close()\n            os._exit(0)\n        s.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 17\\r\\nConnection: close\\r\\n\\r\\nhttp-tls fixture\\n')\n        s.close()\n    except Exception:\n        c.close()\ndef plain_serve():\n    while True:\n        c, _ = plain.accept()\n        c.recv(4096)\n        c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\nok')\n        c.close()\nthreading.Thread(target=plain_serve, daemon=True).start()\nsrv.settimeout(60)\nwhile True:\n    try:\n        c, _ = srv.accept()\n    except socket.timeout:\n        os._exit(0)\n    c.settimeout(5)\n    threading.Thread(target=tls_serve, args=(c,), daemon=True).start()\n"
let port_file = p"tls-fixture-port"
let tls_fixture = spawn run /Users/josh/.local/bin/python3.15 -I -c $tls_code $port_file $fixture_dir ?
var tries = 0
while !port_file.exists()? and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let ports = port_file.read_text()?.split(" ")
port_file.remove()?
let tls_base = f"https://127.0.0.1:{ports[0]}"
let plain_base = f"https://127.0.0.1:{ports[1]}"
match net.request({method: "GET", url: f"{tls_base}/"}) {
  Ok(response) => print f"platform-untrusted: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"platform-untrusted: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", tls_verify: false}) {
  Ok(response) => print f"insecure: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"insecure: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", ca_certificate: p"tls/ca.pem"}) {
  Ok(response) => print f"pinned: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"pinned: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", ca_certificate: "tls/ca.pem"}) {
  Ok(response) => print f"pinned-str: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"pinned-str: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", ca_certificate: p"tls/leaf.pem"}) {
  Ok(response) => print f"leaf-as-root: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"leaf-as-root: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", ca_certificate: p"tls/leaf.key"}) {
  Ok(response) => print f"key-as-root: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"key-as-root: {failure.message}"
}
match net.request({method: "GET", url: f"{tls_base}/", ca_certificate: p"tls/absent.pem"}) {
  Ok(response) => print f"missing-root: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"missing-root: {failure.message}"
}
match net.request({method: "GET", url: f"https://localhost:{ports[0]}/", ca_certificate: p"tls/ca.pem"}) {
  Ok(response) => print f"localhost: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"localhost: {failure.message}"
}
match net.request({method: "GET", url: f"{plain_base}/", timeout: 5s}) {
  Ok(response) => print f"plain-server: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"plain-server: {failure.message}"
}
match net.request({method: "GET", url: f"{plain_base}/", timeout: 5s, tls_verify: false}) {
  Ok(response) => print f"plain-insecure: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"plain-insecure: {failure.message}"
}
match net.request({method: "GET", url: f"http://127.0.0.1:{ports[1]}/", timeout: 5s}) {
  Ok(response) => print f"plain-http: {response.status} {response.body.utf8() ?? ""}"
  Err(failure) => print f"plain-http: {failure.message}"
}
match net.download({url: f"{tls_base}/", dest: p"out/tls.txt", ca_certificate: p"tls/ca.pem"}) {
  Ok(response) => print f"download: {response.status} {response.bytes} {p"out/tls.txt".read_text()?}"
  Err(failure) => print f"download: {failure.message}"
}
match net.download({url: f"{tls_base}/", dest: p"out/untrusted.txt"}) {
  Ok(response) => print f"download-untrusted: {response.status}"
  Err(failure) => print f"download-untrusted: {failure.message} {p"out/untrusted.txt".exists()?}"
}
match net.request({method: "GET", url: f"{tls_base}/"}) {
  Err(NetError.Certificate {message}) => print "typed: certificate"
  else => print "typed: other"
}
match net.request({method: "GET", url: f"{plain_base}/", timeout: 5s}) {
  Err(NetError.Tls {message}) => print "typed: tls"
  else => print "typed: other"
}
let listing = run.text ls -A out ?
print $listing
match net.request({method: "GET", url: f"{tls_base}/stop", tls_verify: false}) {
  Ok(response) => print f"stop: {response.status}"
  Err(failure) => print f"stop: {failure.message}"
}
let tls_status = wait tls_fixture ?
print f"tls fixture exited {tls_status.ok}"
