let c = linux.net_constants()
print "${c.AF_UNIX} ${c.AF_INET} ${c.SOCK_STREAM.bit_or(c.SOCK_NONBLOCK)} ${c.SOL_NETLINK} ${c.TCP_WINDOW_CLAMP} ${c.ARPREQ_SIZE} ${c.IFREQ_SIZE}"
if let Err(e) = linux.socket(c.AF_UNIX, c.SOCK_DGRAM) { print $e.message }
if let Err(e) = linux.socket(c.AF_INET, c.SOCK_STREAM, 6) { print $e.message }
if let Err(e) = linux.bind(3, {family: "unix", address: "@name"}) { print $e.message }
if let Err(e) = linux.bind(3, b"raw") { print $e.message }
if let Err(e) = linux.listen(3) { print $e.message }
if let Err(e) = linux.listen(3, 128) { print $e.message }
if let Err(e) = linux.connect(3, {family: "inet", address: "127.0.0.1", port: 1}) { print $e.message }
if let Err(e) = linux.sendto(3, b"x", {family: "unix", address: "@n"}) { print $e.message }
if let Err(e) = linux.sendto(3, b"x") { print $e.message }
if let Err(e) = linux.sendto(3, b"x", null, 0) { print $e.message }
if let Err(e) = linux.shutdown(3, c.SHUT_RDWR) { print $e.message }
if let Err(e) = linux.getsockname(3) { print $e.message }
if let Err(e) = linux.accept(3, nonblock: true) { print $e.message }
let port = linux.getsockname(-1)?.port
print "${port}"
