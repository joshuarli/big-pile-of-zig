pure errno_of(result: Result[Any, Error]) -> Int {
  if let Err(failure) = result {
    return failure.errno ?? -1
  }
  return 0
}

let root = fs.tempdir()?
let root_path = root.host_path()?
let host_path = fp"{root_path}/data"
host_path.write("abcdefg", mode: 0o644)?
let fd = unix.open_fd(host_path, nonblock: false)?
let opened = unix.fd_stat(fd)?
let named = fs.stat(host_path)?
assert opened.kind == "file" and opened.size == 7
assert opened.mode == named.mode and opened.dev == named.dev and opened.ino == named.ino
host_path.write("ab", mode: 0o644)?
assert unix.fd_stat(fd)?.size == 2
unix.close_fd(fd)
assert errno_of(unix.fd_stat(fd)) == 9
print "ok"
