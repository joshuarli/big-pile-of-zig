proc tail(pem: Bytes) [] {
  net.validate_root_bundle(pem)
}
match net.validate_root_bundle(b"") {
  Err(NetError.Tls {..}) => print "tls"
  else => print "not tls"
}
match tail(b"-----BEGIN CERTIFICATE-----\nAAAA\n") {
  Err(NetError.TrustStore {message}) => print f"tail: {message}"
  else => print "tail: other"
}
let caught: Result[Unit, Error] = try { net.validate_root_bundle(b"\xff")? }
match caught {
  Ok(_) => print "ok"
  Err(e) => print f"try: {e.message}"
}
tail(b"")
print "unreachable"
