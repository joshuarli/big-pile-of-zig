error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 2
}
proc source() [io, error] -> Result[Stream[Int], SourceFailure] {
  let s = items()
  Ok(s)
}
proc consume() [io, error] {
  for item in source() { print $item }
  print "done"
}
consume()
