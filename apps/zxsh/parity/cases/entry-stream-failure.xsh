error E = Missing(message: Str)
proc failure() [] -> Result[Unit, E] { return Err(E.Missing(message: "late failure")) }
stream rows(value: Int) [io, error] -> Stream[Int] {
  defer { print "closed" }
  print "pulled"
  yield value
  failure()?
}
let cursor = rows(7)
for item in cursor { print $item }
print "unreachable"
