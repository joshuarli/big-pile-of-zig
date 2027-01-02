with listener = net.listen("127.0.0.1", 0)? {
  p"redirect.port".write(f"{listener.port}")
  with connection = listener.accept(timeout: 60s)? {
    var head = b""
    while b"\r\n\r\n" not in head {
      let chunk = connection.recv(4096, timeout: 5s)?
      assert chunk != b""
      head = bytes.concat([head, chunk])
      assert head.len() < 16384
    }
    assert head.starts_with(b"GET /begin HTTP/1.1\r\n")
    connection.send(b"HTTP/1.1 302 Found\r\nLocation: https://zxsh-proxy.invalid/fixture\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", timeout: 5s)
  }
}
print "one local redirect request observed"
