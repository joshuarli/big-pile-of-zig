error Problem = Bad
pure choose(r: Result[Str, Problem], use_match: Bool) -> Str? {
  if use_match {
    match r {
      Ok(value) => value
      Err(failure) => failure.message
    }
  } else { null }
}
let good: Result[Str, Problem] = Ok("yes")
let bad: Result[Str, Problem] = Err(Problem.Bad("bad"))
assert choose(good, true) == "yes"
assert choose(bad, true) == "bad"
assert choose(good, false) == null
