p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
match archive.extract(p"a.tar", p"out", .Tar, max_output: 0) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.extract(p"a.tar", p"out2", .Tar, strip_components: 0, max_entries: 1) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
for entry in archive.list(p"a.tar", .Tar, max_entries: 1)? { print $entry.path }
