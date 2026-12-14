p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
p"root".mkdir()?
let root = fs.open_root(p"root")?
match root.extract(p"a.tar", p"gen", .Tar, strip_components: -2) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
print "unreached"
