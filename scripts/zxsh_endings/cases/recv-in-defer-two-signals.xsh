# 3 [s|d]
defer { print "d" }
defer {
  let l = net.listen("127.0.0.1", 0)?
  let c = net.connect("127.0.0.1", l.port)?
  run sh -c r"(sleep 0.15; kill -TERM $PPID; sleep 0.15; kill -INT $PPID) >/dev/null 2>&1 &"
  let r = c.recv(max_bytes: 5, timeout: 900ms)
  print "v"
}
print "s"
