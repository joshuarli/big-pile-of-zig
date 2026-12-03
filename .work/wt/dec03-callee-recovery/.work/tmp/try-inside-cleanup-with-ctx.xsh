proc parsed() [error] -> Int { ctx "current" { "bad".parse_int()? } }
proc reader() [io,error] -> Unit {
 defer {
  let failed: Result[Int] = try { parsed() }
  match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
 }
}
reader()
