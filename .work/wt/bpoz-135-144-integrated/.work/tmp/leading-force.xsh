let xs = collect { yield @[]; yield 3 }
assert xs == [3]
print ${xs.len()}
