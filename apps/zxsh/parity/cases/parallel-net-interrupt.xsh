on SIGINT [io, process] { print "interrupted"; exit 130 }
let owner = process.current_pid()?
let peer = """
import os
import socket
import signal
import sys

signal.signal(signal.SIGINT, signal.SIG_IGN)
with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(2)
    listener.settimeout(8)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    connections = [listener.accept()[0] for _ in range(2)]
    assert os.getppid() == int(sys.argv[1])
    for connection in connections:
        connection.settimeout(4)
        connection.recv(1024)
    os.unlink("port")
    os.kill(int(sys.argv[1]), signal.SIGINT)
    for connection in connections:
        while connection.recv(1024):
            pass
        connection.close()
"""
let fixture = spawn run python3 -I -c $peer $owner ?
var tries = 0
while !p"port".exists() and tries < 1000 {
  time.sleep(10ms)
  tries += 1
}
let port = p"port".read_text()?
let rows = ["a", "b"] |> par-map(jobs: 2) { |item|
  let job = net.start({method: "GET", url: f"http://127.0.0.1:{port}/{item}"})?
  let response = job.wait()?
  response.body
} |> collect()
let status = wait fixture ?
print "not interrupted"
