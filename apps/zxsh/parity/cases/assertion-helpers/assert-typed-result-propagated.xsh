pure checked(value: Int) -> Result[Int, AssertionError] { assert value > 3; value }
let first = checked(5)?
print $first
let second = checked(1)?
print $second
