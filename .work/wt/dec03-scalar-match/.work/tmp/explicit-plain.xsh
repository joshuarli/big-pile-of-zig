error E = Bad
pure f(n: Int) -> Result[Int,E] { return match n {1 => 8, else => 7} }
assert f(2)? == 7
