error LookupError = Bad
pure describe(found: Result[Int, LookupError]) -> Str {
  match found {
    Ok(size) => f"found {size}"
    Err(failure) => f"failed: {failure.message}"
  }
}
let good: Result[Int, LookupError] = Ok(3)
let bad: Result[Int, LookupError] = Err(LookupError.Bad("bad key"))
assert describe(good) == "found 3"
assert describe(bad) == "failed: bad key"
