let peer = """
import os
import socket

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    listener.settimeout(10)
    first, _ = listener.accept()
    with first:
        listener.settimeout(2)
        try:
            second, _ = listener.accept()
        except TimeoutError:
            second = None
        if second is not None:
            second.close()
    with open("parallel", "w") as result:
        result.write(str(second is not None))
    if second is None:
        listener.settimeout(5)
        second, _ = listener.accept()
        second.close()
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port_text = p"port".read_text()?
let port = port_text.parse_int()?
let base = {host: "127.0.0.1", port: port, user: "u", key: p"unused-key", host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", timeout_ms: 4000}
let results = ssh.connect_all({targets: [base, base], jobs: 2})?
assert results[0] is Err(_) and results[1] is Err(_)
let status = wait fixture ?
assert status.ok
print (p"parallel".read_text()?)
p"parallel".remove()?
p"port".remove()?
