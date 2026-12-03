proc attempt() [error] -> Result[Int] { fail "broken" }
ctx "outer" {
  let result = retry [] { ctx "inner" { attempt()? } }
  let _ = result?
}
