pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
let seen: Map[Str, Int] = {first: 7}
let found = choose(map.empty(), seen, false)
print ${found.len()}
