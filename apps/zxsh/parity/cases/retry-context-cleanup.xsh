proc attempt() [error] -> Result[Int] { fail "broken" }
let result = retry [] {
  ctx "phase" {
    defer { print "cleanup" }
    attempt()?
  }
}
result?
