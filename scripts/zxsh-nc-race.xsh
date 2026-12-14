let c = linux.net_constants()
let fd = linux.socket(c.AF_UNIX, c.SOCK_DGRAM)?
let name = f"@ordered-read-{process.current_pid()?}"
linux.bind(fd, {family: "unix", address: name})?
let peer = env.get_or("PEER", "")?
linux.connect(fd, {family: "unix", address: peer})?
let _ = linux.sendto(fd, b"request", null, c.MSG_DONTWAIT)?
let _ = unix.read_fd(0, 1)?
match unix.read_fd(fd, 16384) {
  Ok(data) => print f"ok {data.len()}"
  Err(failure) => print f"error {failure.errno ?? 0}"
}
