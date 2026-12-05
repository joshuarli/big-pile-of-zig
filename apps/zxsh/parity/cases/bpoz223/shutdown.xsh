let h = spawn run /bin/sh -c "touch ready; exec sleep 30" ?
let held = fs.lock(p"lock")?
defer { print (process.kill(h.pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_)) }
while !p"ready".exists() { time.sleep(5ms) }
process.kill(process.current_pid()?, "TERM")?
print "unreachable"
