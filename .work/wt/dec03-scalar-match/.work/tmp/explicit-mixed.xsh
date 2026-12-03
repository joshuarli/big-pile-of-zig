error E = Bad
pure f(n: Int) -> Result[Int,E] { return match n {1 => Err(E.Bad("x")), else => 7} }
assert f(2)? == 7
