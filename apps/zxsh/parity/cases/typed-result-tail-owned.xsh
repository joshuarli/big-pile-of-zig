error Problem = Bad
pure choose(r: Result[Str, Problem]) {
  match r {
    Err(failure) => failure.message
    Ok(value) => value
  }
}
let good: Result[Str, Problem] = Ok("yes" + "!")
let bad: Result[Str, Problem] = Err(Problem.Bad("bad" + "!"))
assert choose(good) == "yes!"
assert choose(bad) == "bad!"
