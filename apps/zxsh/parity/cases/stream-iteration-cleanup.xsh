stream values() [] -> Stream[Int] {
  defer { print "outer" }
  for item in [1, 2] {
    defer { print f"inner:{item}" }
    yield item
  }
}
for value in values() {
  print $value
  break
}
print "done"
