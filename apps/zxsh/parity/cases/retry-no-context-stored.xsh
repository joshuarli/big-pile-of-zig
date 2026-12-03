proc attempt() [error] -> Result[Int] {
  fail "broken"
}
let result = retry [] {
    attempt()?
}
result?
