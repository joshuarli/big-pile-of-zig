pure choose(r: Result[Int, Str]) -> Str {
  match r {
    Ok(value) => f"ok {value}"
    Err(failure) => failure
  }
}
let good: Result[Int, Str] = Ok(3)
let bad: Result[Int, Str] = Err("bad")
assert choose(good) == "ok 3"
assert choose(bad) == "bad"
