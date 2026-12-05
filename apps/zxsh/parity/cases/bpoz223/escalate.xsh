var pid = 0
if true {
  let h = spawn run /bin/sh -c "trap '' TERM; touch ready; exec sleep 30" ?
  pid = h.pid
  while !p"ready".exists() { time.sleep(5ms) }
}
print (process.kill(pid, signal: "0") is Ok(_))
