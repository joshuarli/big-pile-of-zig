p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
let _ = archive.list(p"missing.tar", .Tar, max_entries: -5)?
print "unreached"
