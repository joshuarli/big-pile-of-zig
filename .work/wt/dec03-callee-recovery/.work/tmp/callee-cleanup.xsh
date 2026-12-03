proc parsed(value: Str) [io,error] -> Int {
  defer { print "callee cleanup" }
  ctx "parsing" { value.parse_int()? }
}
let failed: Result[Int] = try { parsed("bad") }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
