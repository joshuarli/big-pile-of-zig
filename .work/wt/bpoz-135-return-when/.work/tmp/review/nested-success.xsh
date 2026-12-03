pure inner() -> Result[Int] { Ok(4) }
pure outer() -> Result[Result[Int]] { Ok(inner()) }
proc choose(value, flag: Bool) {
  return outer() when flag
  outer()
}
let a = choose(0, true)?
let b = choose(1, false)?
print ${a?} ${b?}
