error E = Bad
pure f(n: Int, value: Result[Int,E]) -> Result[Int,E] {
  return match n { 1 => value, else => value }
}
let good: Result[Int,E] = Ok(5)
assert f(2, good)? == 5
