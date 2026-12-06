var pid = 0
if true {
  let h = spawn run /bin/sleep 2 ?
  pid = h.pid
}
print (process.kill(pid, signal: "0") is Ok(_))
