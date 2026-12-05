pure fail() -> Result[Unit, AssertionError] { assert false }
match fail() {
  Err(AssertionError.Failed {message: message}) => print $message
  Ok(_) => print "unexpected"
}
