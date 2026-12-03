proc mark(message: Str) [io] -> Unit { print $message }
proc choose(value = { defer mark("local"); 4 }) [io] -> Int { print "body"; value }
proc leaves(value = if true { defer mark("return cleanup"); return 7 } else { 4 }) [io] -> Int { print "unreached"; value }
print ${choose()}
print ${choose(9)}
print ${leaves()}
