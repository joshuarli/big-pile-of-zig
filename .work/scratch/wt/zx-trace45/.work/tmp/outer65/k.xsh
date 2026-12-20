error OuterError = Failed(message: Str)
proc cleanup(original: ProcessError) -> Result[Unit, ProcessError] {
  Err(original, cause: OuterError.Failed(message: "cleanup cause"))
}
let original_result: Result[Unit, ProcessError] = try { run sh -c "exit 7" }
match original_result {
  Err(original) => { print (original.kind)
    let captured: Result[Unit, ProcessError] = try {
      defer cleanup(original)?
      print "body completed"
    }
    captured?
  }
  else => exit 19
}
