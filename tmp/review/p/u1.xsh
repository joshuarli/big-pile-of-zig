pure noop(value) { }
pure keep(value) { value }
let first: Unit = noop(1)
let xs = [first, first]
print ${xs.len()}
