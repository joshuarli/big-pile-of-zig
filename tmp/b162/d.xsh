proc declared(root: Path) [fs, error] -> Result[Unit] {
  fp"/dev/null/x".mkdir()?
  Ok()
}
let r = declared(p".")
assert r is Err(_)
print "declared converted"
