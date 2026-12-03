error ErrorType = Bad
pure label(n: Int) -> Result[Int, ErrorType] {
 match n {
 1 => Err(ErrorType.Bad("bad"))
 else => n
 }
}
print ${label(2)?}
