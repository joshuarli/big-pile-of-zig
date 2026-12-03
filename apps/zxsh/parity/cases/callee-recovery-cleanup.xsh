proc parsed(value: Str) [io, error] -> Int {
  defer { print "callee cleanup" }
  ctx "reading" {
    value.parse_int()?
  }
}

proc check() [error] -> Unit {
  assert false
}

proc schema(value: Any) [error] -> Int {
  value.require(Int)?
}

proc unsigned(value: Str) [error] -> Int {
  value.parse_uint()?
}

proc explicit_result() [error] -> Result[Int] {
  ctx "callee" { Ok("bad".parse_int()?) }
}

proc cleanup_attempt() [io, error] -> Unit {
  defer {
    let failed: Result[Int] = try { parsed("bad") }
    match failed {
      Ok(_) => { print "unexpected" }
      Err(failure) => { print $failure.message }
    }
  }
}

let failure: Result[Int] = try { parsed("bad") }
match failure {
  Ok(_) => { print "unexpected" }
  Err(failure) => { print $failure.message }
}
let asserted: Result[Unit] = try { check() }
match asserted {
  Ok(_) => { print "unexpected" }
  Err(failure) => { print $failure.message }
}
let schema_failure: Result[Int] = try { schema("bad") }
assert schema_failure is Err(_)
let unsigned_failure: Result[Int] = try { unsigned("-1") }
assert unsigned_failure is Err(_)
let outer = try { explicit_result() }
let data = outer?
match data {
  Ok(_) => { print "unexpected" }
  Err(failure) => { print $failure.message }
}
cleanup_attempt()
