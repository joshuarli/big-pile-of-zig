proc p(fd: Int) [process] {
  unix.close_fd(fd)
}
match p(-1) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message}"
}
