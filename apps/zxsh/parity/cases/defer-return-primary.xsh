proc bad() [io, error] -> Result[Int] {
  defer { assert false }
  fail "original"
}
let result = bad() ?? 7
print $result
