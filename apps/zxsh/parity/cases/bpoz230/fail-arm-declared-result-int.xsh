proc g(x: Int) -> Result[Int] { match x { 1 => fail "one"; else => 5 } }
print ${g(2)?}
print ${g(1)?}
