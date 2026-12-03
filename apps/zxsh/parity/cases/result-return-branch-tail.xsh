proc leaf(value: Int) [error] -> Result[Int] { value }
proc branch(value: Int) [error] -> Result[Int] { if value > 0 { { leaf(value) } } else { 0 } }
assert branch(1)? == 1
assert branch(0)? == 0
proc reverse(value: Int) [error] -> Result[Int] { if value > 0 { 2 } else { { leaf(value) } } }
assert reverse(1)? == 2
assert reverse(0)? == 0
proc wrapped(value: Int) [error] -> Result[Int] { { { if value > 0 { { leaf(value) } } else { 0 } } } }
assert wrapped(1)? == 1
assert wrapped(0)? == 0
proc failing() [error] -> Result[Int] { fail "branch failure" }
proc mixed(value: Bool) [error] -> Result[Int] { if value { { failing() } } else { 7 } }
if let Err(e) = mixed(true) { assert e.message == "branch failure" } else { assert false }
assert mixed(false)? == 7
proc present(value: Int?) [error] -> Result[Int] { if let x = value { leaf(x) } else { 0 } }
assert present(1)? == 1
assert present(null)? == 0
