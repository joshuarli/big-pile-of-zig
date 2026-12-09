p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
match archive.extract(p"a.tar", p"out", .Tar, strip_components: -1) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "unreached"
