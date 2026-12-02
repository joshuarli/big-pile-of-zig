proc close(message: Str) [io] { print $message }
stream rows() [io, error] -> Stream[Int] {
  var message = "before"
  defer close(message)
  message = "after"
  yield 1
}
proc main() [io, error] {
  for item in rows() { print $item; break }
}
