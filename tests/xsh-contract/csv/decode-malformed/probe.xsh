match csv.decode("name,name\n") {
  Err(CodecError.DuplicateKey {..}) => print "duplicate"
  else => print "other"
}
match csv.decode("name,name\nAda,37\n") {
  Err(CodecError.DuplicateKey {..}) => print "duplicate-row"
  else => print "other"
}
match csv.decode("name,age\nAda\n") {
  Err(CodecError.Syntax {..}) => print "width"
  else => print "other"
}
match csv.decode("name\n\"Ada\"tail\n") {
  Err(CodecError.Syntax {..}) => print "quote"
  else => print "other"
}
match csv.decode("name\nAda\n", delimiter: "") {
  Err(CodecError.Options {..}) => print "empty-delim"
  else => print "other"
}
match csv.decode("name\nAda\n", delimiter: "é") {
  Err(CodecError.Options {..}) => print "utf8-delim"
  else => print "other"
}
match csv.decode("name\nAda\n", delimiter: "\"") {
  Err(CodecError.Options {..}) => print "quote-delim"
  else => print "other"
}
