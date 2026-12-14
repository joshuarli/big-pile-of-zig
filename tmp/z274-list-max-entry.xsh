p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
let _ = archive.list(p"a.tar", .Tar, max_entry: -1)?
print "unreached"
