with listener = net.listen("127.0.0.1", 0)? {
  assert listener.port > 0
  match net.listen("127.0.0.1", listener.port) {
    Err(.Io {message, status}) => { assert "net.listen" in message; assert status == null }
    else => assert false
  }
  match listener.accept(timeout: 1ms) {
    Err(.Timeout {..}) => print "timeout"
    else => assert false
  }
}
