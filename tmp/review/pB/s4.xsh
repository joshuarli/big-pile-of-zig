error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  yield 1
  yield 2
}
proc source(n: Int) [io, error] -> Result[Stream[Int], SourceFailure] {
  defer { print "source cleanup" }
  if n > 0 { return Ok(items()) }
  Err(.Missing(message: "none"))
}
proc consume() [io, error] {
  for item in source(1) { print $item; break }
  print "done"
  for item in source(0) { print $item }
  print "unreached"
}
let r = consume()
if let Err(e) = r { print "err" $e.message }
