p"x.txt".write("x")
archive.create(p"a.tar", p".", [p"x.txt"], .Tar)?
p"root".mkdir()?
let root = fs.open_root(p"root")?
root.extract(p"a.tar", p"gen", .Tar, max_entries: -2)?
print "unreached"
