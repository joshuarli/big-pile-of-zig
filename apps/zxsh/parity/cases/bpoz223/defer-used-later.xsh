proc scoped() [io, process, error] -> Result[Unit] {
  let h = spawn run /bin/sleep 2 ?
  defer { print (process.kill(h.pid, signal: "0") is Ok(_)) }
}
scoped()?
