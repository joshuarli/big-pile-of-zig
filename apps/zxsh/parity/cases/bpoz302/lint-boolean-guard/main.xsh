proc validate(jobs: Int) [error] {
  if jobs <= 0 {
    # Preserve domain error identity.
    return error.fail("jobs must be positive")
  }

  let _ = jobs
}

pure positive(value: Float) -> Bool {
  if value <= 0.0 { return false }
  true
}
