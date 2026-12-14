error SourceFailure = Missing(message: Str) : NotFound
var closed = 0
stream items() [io, error] -> Stream[Int] {
  defer { closed += 1; print "close" }
  print "start"
  yield 1
  yield 2
}
proc source(fail: Bool) [io, error] -> Result[Stream[Int], SourceFailure] {
  if fail { Err(.Missing(message: "missing")) } else { Ok(items()) }
}
proc drop() [io, error] {
  let s = source(false)
  print "dropped"
}
drop()
print $closed
