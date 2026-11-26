match codec.decode_bytes("csv", b"name\n\xff\n") {
  Err(CodecError.Encoding {..}) => print "Encoding"
  else => print "other"
}
