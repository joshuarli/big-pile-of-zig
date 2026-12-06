p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
match archive.list(p"a.tar", .Tar, max_output: -1) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "unreached"
