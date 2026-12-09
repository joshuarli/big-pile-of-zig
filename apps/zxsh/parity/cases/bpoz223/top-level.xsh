let h = spawn run /bin/sleep 30 ?
let rows = run.stream --text /bin/sh -c r"echo $$ > pid; touch ready; exec sleep 30" ?
while !p"ready".exists() { time.sleep(5ms) }
let pid = p"pid".read_text()?.trim().parse_int()?
run /bin/rm pid
defer { print (process.kill(pid, signal: "0") is Ok(_)) (process.kill(h.pid, signal: "0") is Ok(_)) }
