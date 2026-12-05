proc leave(mode: Str) [process, fs, time, io, error] -> Result[Unit] {
  let outer = spawn run /bin/sleep 30 ?
  for i in [1] {
    let child = spawn run /bin/sleep 30 ?
    let held = fs.lock(p"lock", nonblocking: true)?
    defer {
      print (process.kill(child.pid, signal: "0") is Ok(_)) (process.kill(outer.pid, signal: "0") is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_))
    }
    if mode == "break" { break }
    if mode == "continue" { continue }
    if mode == "return" { return }
    if mode == "fail" { fail "bad" }
    if mode == "propagate" { let _ = "bad".parse_int()? }
  }
}
for mode in ["fallthrough", "break", "continue", "return", "fail", "propagate"] {
  let result = leave(mode)
  print $mode (result is Ok(_)) (fs.lock(p"lock", nonblocking: true) is Ok(_))
}
