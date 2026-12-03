error E = Bad(message: Str)
proc leaf(value: Int) [error] -> Result[Int, E] { value }
proc branch(value: Int) [error] -> Result[Int, E] { if value > 0 { { leaf(value) } } else { 0 } }
assert branch(1)? == 1
assert branch(0)? == 0
