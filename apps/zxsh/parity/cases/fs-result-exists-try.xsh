proc g() [fs, error] -> Result[Int] {
  let found = fp"/dev/null/x".exists()?
  let dir = fp"/dev/null/x".is_dir()?
  Ok(1)
}
assert g() is Err(_)
print "done"
