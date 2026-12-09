proc start() [process, error] -> Result[ProcessHandle] {
  let h = spawn run /bin/sleep 30 ?
  defer { print (process.kill(h.pid, signal: "0") is Ok(_)) }
  Ok(h)
}
proc keep() [process, fs, error, io] -> Result[Unit] {
  var children: List[ProcessHandle] = []
  if true {
    let h = start()?
    if true { children += [h] }
  }
  print (process.kill(children[0].pid, signal: "0") is Ok(_))
  let lock = { fs.lock(p"lock", nonblocking: true)? }
  print (fs.lock(p"lock", nonblocking: true) is Ok(_))
  fs.unlock(lock)?
}
keep()?
