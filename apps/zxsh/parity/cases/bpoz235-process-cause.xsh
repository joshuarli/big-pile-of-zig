error Owner = Child(handle: ProcessHandle)
error Wrapper = Failed(pid: Int)
proc owned() [process, error] {
  let child = spawn run true ?
  Err(Wrapper.Failed(pid: child.pid), cause: Owner.Child(handle: child))
}
assert owned() is Err(_)
