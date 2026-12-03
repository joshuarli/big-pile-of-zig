error Problem = Bad
pure choose(r: Result[Int, Problem]) -> Result[Str] {
  match r {
    Ok(value) => Ok(f"ok {value}")
    Err(failure) => Ok(failure.message)
  }
}
let good: Result[Int, Problem] = Ok(4)
let bad: Result[Int, Problem] = Err(Problem.Bad("bad"))
assert choose(good)? == "ok 4"
assert choose(bad)? == "bad"
