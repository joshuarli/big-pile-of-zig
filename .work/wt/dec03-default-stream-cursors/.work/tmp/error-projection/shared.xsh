pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
let found = choose([], [7], false)
print ${found.len()}
