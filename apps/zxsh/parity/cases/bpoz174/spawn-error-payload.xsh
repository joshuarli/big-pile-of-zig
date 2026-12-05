error ChildError = Owned(child: ProcessHandle)

proc failing() [process, error] -> Result[Unit] {
  let child = spawn run sh -c "sleep 10" ?
  Err(ChildError.Owned(child:))
}

match failing() {
  Err(ChildError.Owned {child: child}) => {
    defer child.cancel(signal: "TERM", kill_after: 0ms)
    print "${process.list()? |> any .pid == child.pid}"
  }
  Err(error) => print $error.message
  Ok(_) => print "unexpected"
}
print "after"
