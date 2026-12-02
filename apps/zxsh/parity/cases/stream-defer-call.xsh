proc close(message: Str) [io] { print $message }
stream rows() [io, error] -> Stream[Int] {
  defer close("closed")
  yield 1
  yield 2
}
proc main() [io, error] {
  for item in rows() { print $item; break }
  print "after"
}
