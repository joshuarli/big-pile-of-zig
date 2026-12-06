let compiled = regex.compile("a{1001}")?
print json.encode(compiled.find("a"))?
print json.encode(rx"b{2,1001}".find("bbb"))?
match regex.compile("x{1001") {
  Ok(_) => print "compiled"
  Err(e) => print "failed: ${e.message}"
}
