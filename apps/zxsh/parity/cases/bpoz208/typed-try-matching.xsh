pure unwrap(value: Result[Int, Str]) -> Result[Int, Str] {
  value?
}
let bad: Result[Int, Str] = Err("broken")
let _ = unwrap(bad)?
