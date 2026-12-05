proc unwrap(value: Result[Int, Str]) [error] -> Int {
  value?
}
let good: Result[Int, Str] = Ok(7)
assert unwrap(good) == 7
