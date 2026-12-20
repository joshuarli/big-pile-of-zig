let peer = """
import os
import socket

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(3)
    listener.settimeout(8)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    connections = [listener.accept()[0] for _ in range(3)]
    for connection in reversed(connections):
        with connection:
            connection.settimeout(5)
            request = connection.makefile("rb")
            path = request.readline().split()[1]
            while request.readline() not in (b"\\r\\n", b""):
                pass
            connection.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\nConnection: close\\r\\n\\r\\n" + path)
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let port = p"port".read_text()?
let rows = ["a", "b", "c"] |> par-map(jobs: 3) { |item|
  let request = {method: "GET", url: f"http://127.0.0.1:{port}/{item}", timeout: 5s}
  if item == "a" {
    let job = net.start(request)?
    let response = job.wait()?
    response.body
  } else if item == "b" {
    let response = net.request(request)?
    response.body
  } else {
    let replies = net.request_many({requests: [request]})?
    let response = replies[0]?
    response.body
  }
} |> collect()
let status = wait fixture ?
assert status.ok
assert rows == [b"/a", b"/b", b"/c"]
print "ordered"
p"port".remove()?
