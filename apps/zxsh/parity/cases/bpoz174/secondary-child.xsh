error ChildError = Owned(child: ProcessHandle)
error Primary = Failed
proc cleanup(marker: Path) [fs, process, error] {
  let child = spawn run sleep 3 ?
  marker.write(f"{child.pid}")?
  Err(ChildError.Owned(child:))
}
let captured: Result[Unit] = try {
  defer cleanup(p"pid")
  Err(Primary.Failed("first"))?
}
match captured {
  Err(failure) => print (failure.message)
  Ok(_) => print "unexpected"
}
let pid = p"pid".read_text()? as Int
print (process.list()? |> any .pid == pid)
run rm pid
