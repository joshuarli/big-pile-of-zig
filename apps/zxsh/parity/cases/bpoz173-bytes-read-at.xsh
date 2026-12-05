p"f".write("0123456789")
print (bytes.read_at(p"f", 2, 3)?.utf8()?)
print (bytes.read_at(p"f", 10, 0)?.len())
match bytes.read_at(p"f", 8, 5) {
  Ok(data) => print (data.len())
  Err(e) => print (f"short: {e.message}")
}
match bytes.read_at(p"f", -1, 1) {
  Ok(data) => print (data.len())
  Err(e) => print (f"negative: {e.message}")
}
match bytes.read_at(p"f", 0, -1) {
  Ok(data) => print (data.len())
  Err(e) => print (f"length: {e.message}")
}
match bytes.read_at(p"missing", 0, 1) {
  Ok(data) => print (data.len())
  Err(e) => print (f"missing: {e.message}")
}
p"d".mkdir()
match bytes.read_at(p"d", 0, 1, regular: true) {
  Ok(data) => print (data.len())
  Err(e) => print (f"dir: {e.message}")
}
print (io.stdin_read(4)?.len())
match io.stdin_read(0) {
  Ok(data) => print (data.len())
  Err(e) => print (f"stdin: {e.message}")
}
