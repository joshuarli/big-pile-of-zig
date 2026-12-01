proc bad() [error] -> Result[Int] { fail "original" }
proc work() [io, error] -> Result[Int] {
  let items: List[Int] = []
  defer { let item = items[0]; print $item }
  bad()?
}
let result = work() ?? 7
print $result
