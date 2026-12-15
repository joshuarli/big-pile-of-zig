let c = linux.net_constants()
print "${c.AF_UNIX} ${c.AF_INET} ${c.SOCK_STREAM.bit_or(c.SOCK_NONBLOCK)} ${c.SOL_NETLINK} ${c.TCP_WINDOW_CLAMP} ${c.ARPREQ_SIZE} ${c.IFREQ_SIZE}"
let fd = linux.socket(c.AF_UNIX, c.SOCK_DGRAM)?
defer { unix.close_fd(fd) }
let tcp = linux.socket(c.AF_INET, c.SOCK_STREAM, 6)?
unix.close_fd(tcp)?
if let Err(e) = linux.bind(fd, {family: "unix", address: "bpoz300.sock"}) { print $e.message }
if let Err(e) = linux.bind(fd, b"raw") { print $e.message }
if let Err(e) = linux.listen(fd) { print $e.message }
if let Err(e) = linux.listen(fd, 128) { print $e.message }
if let Err(e) = linux.connect(fd, {family: "inet", address: "127.0.0.1", port: 1}) { print $e.message }
if let Err(e) = linux.sendto(fd, b"x", {family: "unix", address: "@n"}) { print $e.message }
if let Err(e) = linux.sendto(fd, b"x") { print $e.message }
if let Err(e) = linux.sendto(fd, b"x", null, 0) { print $e.message }
if let Err(e) = linux.shutdown(fd, c.SHUT_RDWR) { print $e.message }
if let Err(e) = linux.getsockname(fd) { print $e.message }
if let Err(e) = linux.accept(fd, nonblock: true) { print $e.message }
let port = linux.getsockname(-1)?.port
print "${port}"
