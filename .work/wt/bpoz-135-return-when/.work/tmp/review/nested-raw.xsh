pure inner() -> Result[Int] { Ok(4) }
pure outer() -> Result[Result[Int]] { Ok(inner()) }
proc choose(value, flag: Bool) {
  return outer() when flag
  5
}
let _ = choose(0, true)
