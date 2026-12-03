let xs = collect { yield []; yield [3] }
for x in xs { print ${x.len()} }
