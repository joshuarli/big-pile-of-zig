pure bare() { 42 }
proc result() [io] -> Result[Int] { print "result"; 7 }
proc decline() [error] -> Result[Int] { fail "halt" }
proc relay(callback) { callback() }
assert relay(bare)? == 42
assert relay(result)? == 7
let recovered = relay(decline) ?? 0
assert recovered == 0
print "complete"
