pure inner() -> Result[Int] { Ok(4) }
pure outer() -> Result[Result[Int]] { Ok(inner()) }
proc choose(value, flag: Bool) {
  return outer() when flag
  outer()
}
assert choose(0, true) == outer()
assert choose(1, false) == outer()
