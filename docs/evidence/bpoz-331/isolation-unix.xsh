let c = linux.net_constants()
let name = f"@bpoz-probe-{process.current_pid()?}"
let server = linux.socket(c.AF_UNIX, c.SOCK_STREAM)?
defer unix.close_fd(server)
linux.bind(server, {family: "unix", address: name})
linux.listen(server)
let client = linux.socket(c.AF_UNIX, c.SOCK_STREAM)?
defer unix.close_fd(client)
linux.connect(client, linux.getsockname(server)?)
let accepted = linux.accept(server, nonblock: true)?
defer unix.close_fd(accepted.fd)
guard unix.write_fd(client, b"peer")? == 4 and unix.read_fd(accepted.fd, 4)? == b"peer" else { exit 1 }
print "AF_UNIX positive control"
