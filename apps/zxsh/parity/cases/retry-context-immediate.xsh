proc attempt() [error] -> Result[Int] { fail "broken" }
let value = retry [] {
  ctx "phase" { attempt()? }
}?
print $value
