pure validate() -> Result[Unit] { assert false }
match validate() {
  Ok(_) => exit 1
  Err(failure) => print ${failure is AssertionError}
}
