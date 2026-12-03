proc attempt() [error] -> Result[Int] {
  fail "broken"
}
let result = retry [] {
  ctx "phase" {
    attempt()?
  }
}
result?
