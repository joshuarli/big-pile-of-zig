proc scoped() [io, process, error] -> Result[Unit] {
  let h = spawn run /bin/sleep 2 ?
  let pid = h.pid
  errdefer { print (process.kill(pid, signal: "0") is Ok(_)) }
  fail "primary"
}
let _ = scoped()
