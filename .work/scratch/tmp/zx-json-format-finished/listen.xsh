with listener = net.listen("127.0.0.1", 0)? {
  assert listener.port > 0
  match listener.accept(timeout: 1ms) {
    Err(.Timeout {..}) => print "timeout"
    else => fail "expected timeout"
  }
}
