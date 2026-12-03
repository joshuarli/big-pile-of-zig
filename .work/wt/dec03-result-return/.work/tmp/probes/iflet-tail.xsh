proc leaf(value: Int) [error] -> Result[Int] { value }
proc f(value: Int?) [error] -> Result[Int] { if let x = value { leaf(x) } else { 0 } }
assert f(1)? == 1
assert f(null)? == 0
