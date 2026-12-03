pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
pure forward(value) { choose([], value, false) }
let found = forward([7])
print ${found.len()}
