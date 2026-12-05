proc g() [fs, error] -> Result[Int] {
  let data = fp"./absent.bin".read_bytes()?
  Ok(data.len())
}
proc h() [fs, error] -> Result[Int] {
  let rows = fp"./absent.txt".read_lines()?
  Ok(rows.len())
}
assert g() is Err(_)
assert h() is Err(_)
print "done"
