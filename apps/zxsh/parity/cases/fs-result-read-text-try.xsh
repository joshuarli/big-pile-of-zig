proc g(root: Path) [fs, error] -> Result[Unit] {
  let text = fp"{root}/absent.txt".read_text()?
  print $text
  Ok()
}
assert g(p".") is Err(_)
print "done"
