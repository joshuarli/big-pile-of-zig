stream rows(item: Int = {
  defer { print "default cleanup" }
  let number = 6
  number + 1
}) [io, error] -> Stream[Int] {
  defer { print "body cleanup" }
  yield item
  yield item + 1
}
let unopened = rows()
let first = rows()
let second = rows()
print "ready"
for item in first { print $item; break }
for item in second { print $item }
