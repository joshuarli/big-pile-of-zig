match json.decode("[1,") {
  Err(CodecError.Syntax {..}) => print "Syntax"
  else => print "unexpected"
}
match json.decode("{} false") {
  Err(CodecError.Syntax {..}) => print "Syntax"
  else => print "unexpected"
}
match json.decode("1e") {
  Err(CodecError.Syntax {..}) => print "Syntax"
  else => print "unexpected"
}
match json.decode("[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[0]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]") {
  Ok(_value) => print "depth128 ok"
  else => print "depth128 unexpected"
}
match json.decode("[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[0]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]]") {
  Err(CodecError.Limit {..}) => print "depth129 Limit"
  else => print "depth129 unexpected"
}
