match json.decode(r"""{"x":1,"x":2}""") {
  Err(CodecError.DuplicateKey {message: message, ..}) => print f"flat {message}"
  else => print "flat unexpected"
}
match json.decode(r"""{"outer":{"x":1,"x":2}}""") {
  Err(CodecError.DuplicateKey {message: message, ..}) => print f"nested {message}"
  else => print "nested unexpected"
}
