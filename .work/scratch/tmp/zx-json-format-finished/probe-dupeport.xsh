with listener = net.listen("127.0.0.1", 0)? {
  match net.listen("127.0.0.1", listener.port) {
    Err(.Io {message, status}) => { assert "net.listen" in message; assert status == null }
    else => assert false
  }
}
