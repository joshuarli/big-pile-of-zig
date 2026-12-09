proc stop() [fs, io, process, error] {
  let child = spawn run /bin/sleep 30 ?
  let held = fs.lock(p"lock", nonblocking: true)?
  defer { print (process.kill(child.pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_)) }
  exit 7
}
stop()
