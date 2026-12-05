let items = collect {
  if true {
    let h = spawn run /bin/sleep 30 ?
    yield h
  }
}
print (process.kill(items[0].pid, signal: "0") is Ok(_))
