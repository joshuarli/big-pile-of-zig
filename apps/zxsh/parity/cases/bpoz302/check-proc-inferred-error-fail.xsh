proc validate(jobs: Int) [error] {
  if jobs <= 0 {
    return error.fail("jobs must be positive")
  }
}

validate(1)?
