proc close(message: Str) [io] { print $message }
stream rows() [io] -> Stream[Int] {
  defer close("closed")
  yield 1
}
proc main() [io] { for item in rows() { print $item } }
