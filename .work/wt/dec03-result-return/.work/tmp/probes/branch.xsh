proc leaf(value: Int) [error] -> Result[Int] { value }
proc branch(value: Int) [error] -> Result[Int] { if value > 0 { { leaf(value) } } else { 0 } }
print branch(1)?
print branch(0)?
