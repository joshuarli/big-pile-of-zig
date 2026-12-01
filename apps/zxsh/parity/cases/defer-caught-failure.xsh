proc work() [io, error] -> Result[Int] {
  defer { print "remaining" }
  defer { assert false }
  1
}
let result = work() ?? 7
print $result
