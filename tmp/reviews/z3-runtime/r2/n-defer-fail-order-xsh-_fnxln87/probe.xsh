proc f() [io, error] -> Result[Unit] {
  defer { print "first registered" }
  defer { print "second registered" }
  errdefer { print "err cleanup" }
  let r = Err("boom")?
  print "unreached"
}
match f() {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
