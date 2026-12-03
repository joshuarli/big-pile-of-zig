proc mark(name: Str) [io] { print $name }
proc choose(value = { defer mark("local"); 4 }) [io] -> Int { print "body"; value }
print ${choose()}
