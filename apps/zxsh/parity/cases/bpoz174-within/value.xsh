let limits = {short: 3s}
let result: Result[Int] = within limits.short { 7 }
assert result == Ok(7)
var ran = false
within 1s { ran = true }
print $ran
