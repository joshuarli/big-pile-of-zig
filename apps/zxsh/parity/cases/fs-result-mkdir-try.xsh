proc g(root: Path) [fs, error] -> Result[Unit] {
  fp"/dev/null/x".mkdir()?
  Ok()
}
assert g(p".") is Err(_)
print "done"
