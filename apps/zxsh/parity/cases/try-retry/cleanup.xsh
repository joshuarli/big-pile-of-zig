##! Cleanup module witness.
## Runs lexical cleanup after failure.
export proc exercise() [error] {
  defer { print "module cleanup" }
  let _ = "module failure".parse_int()?
}
