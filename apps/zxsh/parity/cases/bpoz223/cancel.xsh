var pid = 0
let timed = within 1s {
  let h = spawn run /bin/sh -c "touch ready; exec sleep 30" ?
  pid = h.pid
  while !p"ready".exists() { time.sleep(5ms) }
  let held = fs.lock(p"lock")?
  defer { print (process.kill(pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_)) }
  time.sleep(30s)
  1
}
print (timed is Err(_)) (process.kill(pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_))
