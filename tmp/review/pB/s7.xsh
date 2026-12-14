error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 2
}
proc source() [io, error] -> Result[Stream[Int], SourceFailure] { Ok(items()) }
proc first() [io, error] {
  for item in source() {
    for inner in source() { print "$item $inner"; break }
    if item == 2 { return item }
  }
  0
}
print ${first()?}
