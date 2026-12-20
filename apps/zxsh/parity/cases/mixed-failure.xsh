proc reply(fd: Int, status: Int, value: Any) {
  let body = if status == 204 { "" } else { codec.encode("json", value)? }
  let wire = bytes.from_text(body)
  var sent = 0
  while sent < wire.len() {
    sent += unix.write_fd(fd, wire[sent..])?
  }
  unix.close_fd(fd)
}
let result = reply(-1, 200, "test")
assert result is Err(_)
