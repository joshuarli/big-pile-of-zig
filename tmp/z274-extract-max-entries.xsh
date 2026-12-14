p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
archive.extract(p"a.tar", p"out", .Tar, max_entries: -1)?
print "unreached"
