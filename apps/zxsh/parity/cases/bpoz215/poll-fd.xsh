p"input".write("data")?
let fd = unix.open_fd(p"input")?
assert unix.poll_fd(fd, [])?.is_empty()
assert unix.poll_fd(fd, ["readable"], timeout_ms: 50)? == ["readable"]
assert unix.poll_fd(fd, ["unknown"]) is Err(_)
assert unix.poll_fd(fd, ["readable"], timeout_ms: -2) is Err(_)
unix.close_fd(fd)?
assert unix.poll_fd(fd, [])? == ["invalid"]
