error ChildError = Owned(child: ProcessHandle)
let captured: Result[Unit] = try {
  env ({XSH_SCOPE_CHILD: "inner"}) {
    let child = spawn run sleep 2 ?
    Err(ChildError.Owned(child: child))?
  }?
}
print "unreachable"
