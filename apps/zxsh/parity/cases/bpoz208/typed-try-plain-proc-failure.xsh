proc unwrap(value: Result[Int, Str]) [error] -> Int {
  value?
}
let bad: Result[Int, Str] = Err("broken")
let _ = unwrap(bad)
