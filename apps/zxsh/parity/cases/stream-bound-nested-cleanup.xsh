proc close(message: Str) [io] { print $message }
stream child() [io, error] -> Stream[Int] {
  defer close("child-close")
  for n in range(4) {
    print f"pull {n}"
    yield n
  }
}
stream parent() [io, error] -> Stream[Int] {
  defer close("parent-close")
  print "parent-start"
  yield @child()
  print "parent-after"
  yield 99
}
proc main() [io, error] {
  let source = parent()
  print "created"
  for n in source {
    print f"row {n}"
    if n == 1 { break }
  }
  print "consumer-after"
}
