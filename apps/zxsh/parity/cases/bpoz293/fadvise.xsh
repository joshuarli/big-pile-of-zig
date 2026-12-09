let root = fs.tempdir()?.host_path()?
let file = fp"{root}/data"
file.write("abcdef")
let fd = unix.open_fd(file)?
for advice in ["normal", "sequential", "random", "noreuse", "willneed", "dontneed", "bogus"] {
  match unix.fadvise(fd, 0, 0, advice) {
    Ok(_) => print f"{advice}: ok"
    Err(failure) => print f"{advice}: {failure.message}"
  }
}
match unix.fadvise(fd, -1, 0, "normal") {
  Ok(_) => print "negative: ok"
  Err(failure) => print f"negative: {failure.message}"
}
match unix.fadvise(-1, 0, 0, "normal") {
  Ok(_) => print "bad fd: ok"
  Err(failure) => print f"bad fd: {failure.message}"
}
unix.close_fd(fd)?
test.error_kind(unix.fadvise(-1, 0, 0, "normal"), "unix-fadvise")?
