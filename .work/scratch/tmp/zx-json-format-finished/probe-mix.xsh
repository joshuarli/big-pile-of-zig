proc write_value(fd: Int, value: Int) {
  let text = codec.encode("json", value)?
  let count = unix.write_fd(fd, bytes.from_text(text))?
  assert count > 0
}
let result: Result[Unit, Error] = write_value(-1, 2)
assert result is Err(_)
