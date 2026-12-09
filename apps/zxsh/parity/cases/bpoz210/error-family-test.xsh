pure validate(ok: Bool) -> Result[Unit] {
  guard ok else { return error.fail("failed") }
}
match validate(false) {
  Ok(_) => exit 1
  Err(failure) => print ${failure is AssertionError}
}
