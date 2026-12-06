var pid = 0
tempdir t {
  let child = spawn run /bin/sh -c "touch ${t}/ready; exec sleep 30" ?
  pid = child.pid
  while !fp"{t}/ready".exists() { time.sleep(5ms) }
}
print (process.kill(pid, signal: "0") is Ok(_))
