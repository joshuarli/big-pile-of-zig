let failure = try run.text false
if let Err(process_error) = failure {
  if let Err(mismatch) = process_error.require(Str) {
    print $mismatch.message
  }
}
