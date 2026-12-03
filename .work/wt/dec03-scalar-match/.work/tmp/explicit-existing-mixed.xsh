error E = Bad
pure f(n: Int, value: Result[Int,E]) -> Result[Int,E] {
  return match n { 1 => value, else => 7 }
}
