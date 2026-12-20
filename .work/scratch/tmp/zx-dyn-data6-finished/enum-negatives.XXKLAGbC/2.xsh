error ProofError = Failed(message: Str)
proc check() -> Result[Unit] {
  return Err(.Failed("missing"))
}
