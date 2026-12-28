let listener = net.listen("127.0.0.1", 0)?
let client = net.connect("127.0.0.1", listener.port, timeout: 5s)?
let server = listener.accept(timeout: 5s)?
defer listener.close()
defer client.close()
defer server.close()
client.send(b"peer", timeout: 5s)
guard server.recv(4, timeout: 5s)? == b"peer" else { exit 1 }
print "loopback positive control"
