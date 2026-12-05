proc g() [fs, error] -> Result[Unit] {
  fp"/dev/null/x".mkdir()
  Ok()
}
assert g() is Err(_)
print "done"
