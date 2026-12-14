let root = 1
with root = fs.open_root(p".")? { print "in" }
print $root
