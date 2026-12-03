error ErrorType = Bad
pure label(n: Int) -> Result[Int, ErrorType] {
 match n {
 1 => 5
 else => n
 }
}
print ${label(2)?}
