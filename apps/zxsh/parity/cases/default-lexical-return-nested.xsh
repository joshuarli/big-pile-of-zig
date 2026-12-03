proc mark(name: Str, value: Int) [io] -> Int { print $name; value }
proc inner(value = if true { defer { print "inner cleanup" }; return 7 } else { 2 }) [io] -> Int { print "inner body"; value }
proc outer(value = inner(), later = mark("later", 2)) [io] -> Int { print "outer body"; value + later }
proc caller() [io] -> Int { defer { print "caller cleanup" }; print ${outer()}; 42 }
print ${caller()}
