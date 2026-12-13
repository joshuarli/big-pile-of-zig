let peer = """
import os
import socket

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    listener.settimeout(10)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    conn, _ = listener.accept()
    with conn:
        conn.settimeout(10)
        request = conn.makefile("rb")
        while line := request.readline():
            if line == b"\\r\\n":
                break
        conn.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\n\\r\\nok")
        try:
            closed = conn.recv(1) == b""
        except TimeoutError:
            closed = False
        with open("closed", "w") as result:
            result.write(str(closed))
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port = p"port".read_text()?
let response = net.request({method: "GET", url: f"http://127.0.0.1:{port}/"})?
assert response.status == 200
net.close_pool()?
let status = wait fixture ?
assert status.ok
print (p"closed".read_text()?)
p"port".remove()?
p"closed".remove()?
