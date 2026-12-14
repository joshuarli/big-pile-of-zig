proc f() -> Result[Str] {
  let t = run.text false
  Ok(t)
}
match f() { Ok(_) => print "ok"; Err(e) => print "err" }
