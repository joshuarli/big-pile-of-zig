error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 2
}
proc source() [io, error] -> Result[Stream[Int], SourceFailure] { Ok(items()) }
proc relay() [io, error] -> Result[Stream[Int], SourceFailure] { source() }
proc consume() [io, error] {
  for item in relay() { print $item }
  print "done"
}
consume()
