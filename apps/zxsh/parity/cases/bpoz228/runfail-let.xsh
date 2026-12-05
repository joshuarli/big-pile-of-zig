proc f() -> Result[Unit] {
  run false
  Ok()
}
let r = f()
print "after"
match r { Ok(_) => print "ok"; Err(e) => print "err" }
