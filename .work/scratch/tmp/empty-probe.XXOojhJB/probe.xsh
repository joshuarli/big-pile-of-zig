tempdir dir {
  let path = fp"{dir}/empty"
  path.write("kept")
  let fd = unix.open_fd(path, write: true)?
  assert unix.write_fd(fd, b"")? == 0
  unix.close_fd(fd)?
  assert unix.write_fd(fd, b"") is Err(is HostIo)
  assert path.read_bytes()? == b"kept"
}

