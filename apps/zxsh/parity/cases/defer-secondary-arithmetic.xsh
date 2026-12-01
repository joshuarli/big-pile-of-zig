proc bad() [error] -> Result[Int] { fail "original" }
proc work() [io, error] -> Result[Int] {
  defer { print "remaining" }
  defer { let divisor = 0; let value = 1 / divisor; print $value }
  bad()?
}
let result = work() ?? 7
print $result
