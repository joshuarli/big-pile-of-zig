proc g() [fs, error] -> Result[Unit] {
  fp"/dev/null/x".write("a")?
  Ok()
}
proc h() [fs, error] -> Result[Unit] {
  fp"/dev/null/x".write_atomic("a")
  Ok()
}
assert g() is Err(_)
assert h() is Err(_)
print "done"
