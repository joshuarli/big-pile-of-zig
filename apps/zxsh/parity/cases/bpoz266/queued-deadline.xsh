let peer = """
import os
import socket
import time

with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(64)
    listener.settimeout(10)
    with open("port.part", "w") as port:
        port.write(str(listener.getsockname()[1]))
    os.rename("port.part", "port")
    connections = [listener.accept()[0] for _ in range(32)]
    open("ready", "w").close()
    limit = time.monotonic() + 5
    while not os.path.exists("done") and time.monotonic() < limit:
        time.sleep(0.01)
    with open("before-release", "w") as result:
        result.write(str(os.path.exists("done")))
    for connection in connections:
        connection.close()
"""
let fixture = spawn run python3 -I -c $peer ?
var tries = 0
while !p"port".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let port = p"port".read_text()?
let url = f"http://127.0.0.1:{port}/"
let job_0 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_1 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_2 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_3 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_4 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_5 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_6 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_7 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_8 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_9 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_10 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_11 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_12 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_13 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_14 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_15 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_16 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_17 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_18 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_19 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_20 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_21 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_22 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_23 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_24 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_25 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_26 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_27 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_28 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_29 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_30 = net.start({method: "GET", url: url, max_body_bytes: 1})?
let job_31 = net.start({method: "GET", url: url, max_body_bytes: 1})?
tries = 0
while !p"ready".exists() and tries < 1000 {
    time.sleep(10ms)
    tries += 1
}
let queued = net.start({method: "GET", url: url, max_body_bytes: 1, timeout: 100ms})?
let outcome = queued.wait()
test.error_kind(outcome, "net-timeout")?
match outcome {
    Ok(_) => print "unexpected success"
    Err(e) => print ${e.message}
}
p"done".write(b"")?
job_0.cancel()?
job_1.cancel()?
job_2.cancel()?
job_3.cancel()?
job_4.cancel()?
job_5.cancel()?
job_6.cancel()?
job_7.cancel()?
job_8.cancel()?
job_9.cancel()?
job_10.cancel()?
job_11.cancel()?
job_12.cancel()?
job_13.cancel()?
job_14.cancel()?
job_15.cancel()?
job_16.cancel()?
job_17.cancel()?
job_18.cancel()?
job_19.cancel()?
job_20.cancel()?
job_21.cancel()?
job_22.cancel()?
job_23.cancel()?
job_24.cancel()?
job_25.cancel()?
job_26.cancel()?
job_27.cancel()?
job_28.cancel()?
job_29.cancel()?
job_30.cancel()?
job_31.cancel()?
let status = wait fixture ?
assert status.ok
print (p"before-release".read_text()?)
p"port".remove()?
p"ready".remove()?
p"done".remove()?
p"before-release".remove()?
