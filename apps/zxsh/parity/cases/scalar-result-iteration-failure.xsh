error SourceFailure = Missing(source: Str) : NotFound
proc missing() [error] -> Result[Bytes, SourceFailure] { Err(SourceFailure.Missing(source: "bytes")) }
ctx "iteration" {
  defer { print "cleanup" }
  for octet in missing() { print "unreached" }
}
