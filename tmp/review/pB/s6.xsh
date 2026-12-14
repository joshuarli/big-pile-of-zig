error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 0
  yield 2
}
proc source() [io, error] -> Result[Stream[Int], SourceFailure] { Ok(items()) }
proc copy() [io, error] {
  [10 / item for item in source()]
}
let a = copy()
print "unreached"
