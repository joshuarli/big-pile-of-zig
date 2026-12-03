error Problem = Bad
pure choose(r: Result[Int, Problem]) -> Result[Str] {
  match r {
    Ok(value) => f"ok {value}"
    Err(failure) => Ok(failure.message)
  }
}
let good: Result[Int, Problem] = Ok(4)
assert choose(good)? == "ok 4"
