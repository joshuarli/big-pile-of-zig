let a = fs.stat(p"missing")
print f"{a is Err(is NotFound)}"
match a {
  Ok(_) => print "unexpected"
  Err(failure) => print f"{failure is NotFound} {failure.errno ?? -1}"
}
print f"{p"missing".metadata() is Err(is NotFound)}"
print f"{fs.stat(p".") is Err(is NotFound)}"
