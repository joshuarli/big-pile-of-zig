let value = 5
proc mark(label: Str, value: Int) [io] -> Int { print $label; value }
proc choose(left = mark("left", value), right = mark("right", 2)) [io] -> Int { left + right }
proc caller(value: Int) [io] -> Int { choose(right: mark("supplied", value)) }
print ${choose()}
print ${caller(9)}
print ${choose(8, 9)}
