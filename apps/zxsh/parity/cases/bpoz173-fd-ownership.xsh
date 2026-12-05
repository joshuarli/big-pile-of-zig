p"log".write("head\n")
let fd = unix.open_fd(p"/dev/null")?
var open = true
defer { if open { unix.close_fd(fd) } }
unix.redirect_fd(fd, p"log", write: true, append: true)
let data = bytes.from_text("tail line\n")
var offset = 0
while offset < data.len() {
  let written = unix.write_fd(fd, data[offset..])?
  assert written > 0, "append made no progress"
  offset += written
}
open = false
unix.close_fd(fd)
print (p"log".read_text()?)
match unix.close_fd(fd) {
  Ok(_) => print ("closed twice")
  Err(e) => print (f"second close: {e.message}")
}
match unix.close_fd(1) {
  Ok(_) => print ("closed stdout")
  Err(e) => print (f"stdout close: {e.message}")
}
match unix.write_fd(fd, b"x") {
  Ok(count) => print (f"wrote {count}")
  Err(e) => print (f"closed write: {e.message}")
}
match unix.open_fd(p"missing/file") {
  Ok(_) => print ("opened missing")
  Err(e) => print (f"open: {e.message}")
}
match unix.redirect_fd(fd, p"log", append: true) {
  Ok(_) => print ("redirected")
  Err(e) => print (f"redirect: {e.message}")
}
match unix.redirect_fd(-1, p"log") {
  Ok(_) => print ("redirected")
  Err(e) => print (f"redirect: {e.message}")
}
