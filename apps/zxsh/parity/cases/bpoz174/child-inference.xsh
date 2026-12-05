error Owner = Child(handle: ProcessHandle)
proc owned() [process, error] {
  let handle = spawn run sleep 1 ?
  Err(Owner.Child(handle:))
}
match owned() {
  Err(Owner.Child {handle: handle}) => {
    defer handle.cancel(signal: "TERM", kill_after: 0ms)
    print (process.list()? |> any .pid == handle.pid)
  }
  Ok(_) => print "unexpected"
}
