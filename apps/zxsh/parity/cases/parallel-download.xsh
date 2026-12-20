let peer = """
import os
import socket

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(2)
    listener.settimeout(8)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    for trial in range(4):
        connections = [listener.accept()[0] for _ in range(2)]
        for connection in reversed(connections):
            with connection:
                connection.settimeout(5)
                request = connection.makefile("rb")
                path = request.readline().split()[1]
                while request.readline() not in (b"\\r\\n", b""):
                    pass
                if trial == 3:
                    path = b"/"
                connection.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\n" + path)
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let port = p"port".read_text()?
let rows = ["a", "b"] |> par-map(jobs: 2) { |item|
  let file = fp"out/{item}"
  let response = net.download({url: f"http://127.0.0.1:{port}/{item}", dest: file, timeout: 5s, overwrite: true})?
  assert response.bytes == 2
  file.read_bytes()?
} |> collect()
for overwrite in [false, true] {
  let results = ["a", "b"] |> par-map(jobs: 2) { |item|
    let result = net.download({url: f"http://127.0.0.1:{port}/{item}", dest: p"out/shared", timeout: 5s, overwrite: overwrite})
    result is Ok(_)
  } |> collect()
  if overwrite { assert results == [true, true] } else { assert results[0] != results[1] }
  let contents = p"out/shared".read_bytes()?
  assert contents == b"/a" or contents == b"/b"
}
let before = p"out/shared".read_bytes()?
let failed = ["a", "b"] |> par-map(jobs: 2) { |item|
  let result = net.download({url: f"http://127.0.0.1:{port}/{item}", dest: p"out/shared", timeout: 5s, overwrite: true})
  result is Err(_)
} |> collect()
assert failed == [true, true]
assert p"out/shared".read_bytes()? == before
p"out/shared".remove()?
let status = wait fixture ?
assert status.ok
assert rows == [b"/a", b"/b"]
print "ordered"
p"out/a".remove()?
p"out/b".remove()?
p"out".remove()?
p"port".remove()?
