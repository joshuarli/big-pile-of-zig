p"data".write("abcdefgh")
let fd = unix.open_fd(p"data")?
let first = unix.read_fd(fd, 3)?
print (first.utf8()?)
print (unix.seek_fd(fd, 0, whence: "current")?)
let rest = unix.read_fd(fd, 100)?
print (f"{rest.len()} {rest.utf8()?}")
print (unix.read_fd(fd, 100)?.len())
print (unix.seek_fd(fd, 2)?)
print (unix.read_fd(fd, 2)?.utf8()?)
print (unix.seek_fd(fd, -1, whence: "end")?)
let info = unix.fd_info(fd)?
print (info.access)
print (info.flags.join(","))
print (info.ino == fs.stat(p"data")?.ino)
match unix.seek_fd(fd, -1) {
  Ok(at) => print (at)
  Err(e) => print (f"seek: {e.message}")
}
match unix.seek_fd(fd, 0, whence: "middle") {
  Ok(at) => print (at)
  Err(e) => print (f"seek: {e.message}")
}
match unix.read_fd(fd, 0) {
  Ok(chunk) => print (chunk.len())
  Err(e) => print (f"read: {e.message}")
}
unix.close_fd(fd)
match unix.read_fd(fd, 4) {
  Ok(chunk) => print (chunk.len())
  Err(e) => print (f"read closed: {e.message}")
}
match unix.fd_info(fd) {
  Ok(_) => print ("info")
  Err(e) => print (f"info closed: {e.message}")
}
let writer = unix.open_fd(p"data", write: true, flags: ["append"])?
let appended = unix.write_fd(writer, b"!")?
print (appended)
print (unix.fd_info(writer)?.access)
print (unix.fd_info(writer)?.flags.join(","))
unix.close_fd(writer)
print (p"data".read_text()?)
match unix.open_fd(p"data", flags: ["bogus"]) {
  Ok(_) => print ("opened")
  Err(e) => print (f"open: {e.message}")
}
