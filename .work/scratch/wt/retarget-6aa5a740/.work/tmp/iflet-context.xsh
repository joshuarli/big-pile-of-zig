enum Run { Ran(Int), Unavailable(Str) }
proc choose(value: Result[Int]) [error] -> Result[Run, Error] {
  if let Ok(n) = value {
    Ok(.Ran(n))
  } else {
    Ok(.Unavailable("missing"))
  }
}
let value: Result[Int] = Ok(3)
assert choose(value)? == Run.Ran(3)
