type Options = {timeout: Int}
proc connect_bounded(fd: Int, target, opts: Options) [net, process, error] {
  if opts.timeout < 0 { linux.connect(fd, target) } else { linux.connect(fd, target) }
}
for timeout in [-1, 0] {
  let outcome = connect_bounded(-1, {family: "inet", address: "127.0.0.1", port: 80}, {timeout: timeout})
  assert match outcome { Err(_) => true; Ok(_) => false }
  print "rejected"
}
let raw = connect_bounded(-1, b"raw", {timeout: 1})
print "${raw is Err(_)}"
