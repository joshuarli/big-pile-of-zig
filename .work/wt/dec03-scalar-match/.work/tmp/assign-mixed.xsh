error E = Bad
let f: Result[Int,E] = match 1 {1 => Err(E.Bad("x")), else => 7}
