error ReadError = Bad(message: Str)
proc fail_default() [io, error] -> Result[Int, ReadError] {
  defer { print "default cleanup" }
  print "default called"
  return Err(ReadError.Bad(message: "failed default"))
}
stream rows(item: Int = fail_default()?) [io, error] -> Stream[Int] {
  defer { print "body cleanup" }
  yield item
  yield item + 1
}
let _ = rows()
let pending = rows()
print "ready"
for item in rows(7) { print $item; break }
for item in pending { print $item }
