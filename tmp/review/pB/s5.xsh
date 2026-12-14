error SourceFailure = Missing(message: Str) : NotFound
stream items() [io, error] -> Stream[Int] {
  defer { print "close" }
  print "pull"
  yield 1
  yield 2
}
proc source(n: Int) [io, error] -> Result[Stream[Int], SourceFailure] {
  defer { print "source cleanup" }
  if n > 0 { return Ok(items()) }
  Err(.Missing(message: "none"))
}
proc copy(n: Int) [io, error] {
  defer { print "copy cleanup" }
  [item * 10 for item in source(n)]
}
let a = copy(1)?
print ${a.len()}
let b = copy(0)
if let Err(e) = b { print "err" $e.message }
let c = copy(0)?
