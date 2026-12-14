error Owner = Child(handle: ProcessHandle)
proc owned() [process, error] {
  let child = spawn run true ?
  Err(Owner.Child(handle: child))
}
proc launch() { let child = spawn run true ?; child }
reveal_type(owned())
reveal_type(launch())
