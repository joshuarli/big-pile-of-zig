error StoreError = Gone() : Vanished | Busy() : PermissionDenied
proc typed(b: Bool) [error] -> Result[Int, StoreError] {
  if b { Err(.Gone()) } else { Err(.Busy()) }
}
proc okr() -> Result[Int] { Ok(1) }
proc generic() -> Result[Str] { Err(error.failure("plain")) }
proc missing() [fs, error] -> Result[Str] {
  p"/definitely/missing/bpoz288-facet".unlink()?
  Ok("")
}
proc classify(label: Str, r: Result[Str]) [error] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(is NotFound) => print f"{label}: not-found"
    Err(is HostIo) => print f"{label}: host-io"
    Err(error) => print f"{label}: other"
  }
}
match typed(true) {
  Ok(_) => { print "ok" }
  Err(is Vanished) => { print "vanished" }
  Err(is PermissionDenied) => { print "denied" }
  Err(_) => { print "other" }
}
match typed(false) {
  Ok(_) => { print "ok" }
  Err(is Vanished) | Err(is PermissionDenied) => { print "vanished-or-denied" }
  Err(_) => { print "other" }
}
match typed(true) {
  Ok(_) => { print "ok" }
  Err(error) => { print f"binding: {error is Vanished}" }
}
print (typed(true) is Err(is Vanished)) (typed(true) is Err(is PermissionDenied)) (typed(false) is Err(is PermissionDenied))
print (okr() is Err(is NotFound)) (okr() is Ok(1))
print (generic() is Err(is HostIo)) (generic() is Err(is NotFound))
let e: Error = error.failure("plain")
print (e is NotFound) (e is Vanished)
match e {
  is Vanished => { print "custom" }
  else => { print "none" }
}
classify("missing", missing())
classify("generic", generic())
classify("ok", Ok("x"))
let below = p"/dev/null/child"
print (below.read_text() is Err(is HostIo))
let command = process.command_argv("/definitely/not/here", ["/definitely/not/here"])
print (process.run(command) is Err(is NotFound))
print (process.run(command) is Err(is ProcessFailure))
proc dynamic_id(x: Any) -> Any { x }
print (dynamic_id(1) is PermissionDenied)
match dynamic_id(1) {
  is Vanished => { print "custom" }
  is NotFound => { print "not-found" }
  else => { print "dynamic-other" }
}
