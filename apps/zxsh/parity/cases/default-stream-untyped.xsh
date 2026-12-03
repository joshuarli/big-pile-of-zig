proc bad() [io, error] -> Result[Int] {
  defer { print "default cleanup" }
  print "default called"
  fail "failed default"
}
stream rows(item: Int = bad()?) [io, error] -> Stream[Int] {
  defer { print "body cleanup" }
  yield item
}
let pending = rows()
print "ready"
for item in pending { print $item }
