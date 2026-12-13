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
        conn.settimeout(3)
        try:
            while conn.recv(4096):
                pass
        except TimeoutError:
            pass
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port = p"port".read_text()?
let result = net.request({method: "GET", url: f"https://127.0.0.1:{port}/", tls_verify: false, connect_timeout: 2s, tls_timeout: 100ms})
test.error_kind(result, "net-tls-timeout")?
let status = wait fixture ?
assert status.ok
p"port".remove()?
if let Err(e) = result { print $e.message }
