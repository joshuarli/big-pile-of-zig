let h: ProcessHandle = loop {
  let child = spawn run /bin/sleep 30 ?
  break child
}
print (process.kill(h.pid, signal: "0") is Ok(_))
