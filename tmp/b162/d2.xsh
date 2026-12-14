proc declared(root: Path) [fs, error] -> Result[Unit] {
  let text = fp"{root}/absent.txt".read_text()?
  print $text
  Ok()
}
assert declared(p".") is Err(_)
print "declared converted"
