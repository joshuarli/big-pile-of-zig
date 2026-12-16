proc validate(jobs: Int) [error] {
  if jobs <= 0 {
    return error.fail("jobs must be positive")
  }
}

let x: Int = validate(1)
print $x
