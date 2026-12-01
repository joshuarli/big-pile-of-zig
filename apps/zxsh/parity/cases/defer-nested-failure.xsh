proc work() [io, error] -> Result[Int] {
  defer { print "outer" }
  defer { defer { assert false }; print "inner" }
  1
}
let result = work() ?? 7
print $result
