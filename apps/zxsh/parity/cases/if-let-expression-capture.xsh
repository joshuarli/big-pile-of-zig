pure present() -> Result[Int] { Ok(4) }
proc missing() [error] -> Result[Int] { fail "missing" }
pure pick(outcome: Result[Int]) -> Int {
  let picked = if let Ok(item) = outcome { item + 1 } else { 0 }
  picked
}
print ${pick(present())} ${pick(missing())}
