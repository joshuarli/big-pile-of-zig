proc cleanup() [process, error] { run false }
proc work() [process, error] -> Result[Int] {
  defer { cleanup() }
  fail "original"
}
let result = work() ?? 7
print $result
