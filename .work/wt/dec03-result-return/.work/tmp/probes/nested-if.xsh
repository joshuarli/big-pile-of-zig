proc leaf(value: Int) [error] -> Result[Int] { value }
proc wrapped(value: Int) [error] -> Result[Int] { { if value > 0 { { leaf(value) } } else { 0 } } }
assert wrapped(1)? == 1
assert wrapped(0)? == 0
