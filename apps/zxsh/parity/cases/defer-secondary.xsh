proc bad() [error] -> Result[Int] { fail "original" }
proc work() [io, error] -> Result[Int] {
  defer { print "remaining" }
  defer { assert false }
  bad()?
}
let result = work() ?? 7
print $result
