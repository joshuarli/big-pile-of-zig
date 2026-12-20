enum Run { Ran(Int), Unavailable(Str) }
proc choose(value: Result[Int]) [error] -> Result[Run, Error] {
  if let Ok(n) = value {
    Ok(.Ran(n))
  } else {
    Ok(.Unavailable("missing"))
  }
}
let value: Result[Int] = Ok(3)
let missing: Result[Int] = Err(error.failure("missing"))
assert choose(value)? is Ran(3)
assert choose(missing)? is Unavailable("missing")
