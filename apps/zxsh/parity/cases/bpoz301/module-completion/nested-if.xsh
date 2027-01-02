proc notify(n: Int) { let x = match n { 0 => if n == 0 { fail "zero" } else { n }, else => n }; print $x }
proc report(value: Result[Any]) [io] { print ${value is Ok(_)} }
report(notify(0))
report(notify(1))
