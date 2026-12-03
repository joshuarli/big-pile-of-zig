proc mark(name: Str, value: Int) [io] -> Int { print $name; value }
proc choose(value = if true { defer { print "default cleanup" }; return 7 } else { 2 }, later = mark("later", 2)) [io] -> Int { print "body"; value + later }
proc caller() [io] -> Int { defer { print "caller cleanup" }; print ${choose()}; 42 }
print ${caller()}
print ${choose(4, 5)}
