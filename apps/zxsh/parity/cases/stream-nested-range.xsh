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
  for n in parent() { print f"row {n}"; break }
  print "consumer-after"
}
