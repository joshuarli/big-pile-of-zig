var pid = 0
if true {
  defer {
    let plan = process.command_argv(p"/bin/sleep", ["sleep", "30"])
    let h = spawn plan?
    pid = h.pid
    let held = fs.lock(p"lock", nonblocking: true)?
  }
}
print (process.kill(pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_))
