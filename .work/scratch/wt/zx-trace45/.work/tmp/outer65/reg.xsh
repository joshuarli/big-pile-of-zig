error OuterError = Failed(message: Str)
proc cleanup(original: ProcessError) -> Result[Unit, ProcessError] {
  Err(original, cause: OuterError.Failed(message: "cleanup cause"))
}
let r: Result[Unit, ProcessError] = try { run /bin/sh -c "exit 7" }
if let Err(original) = r {
  print (original.kind)

  let captured: Result[Unit, ProcessError] = try {
    defer cleanup(original)?
    print "body completed"
  }
  captured?
}

