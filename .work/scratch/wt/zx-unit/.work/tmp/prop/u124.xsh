pure f(m: Map[Str, Int]) -> Int { m.get("k")? }
let m: Map[Str, Int] = {}
let r = try { f(m) }
assert r is Err(_)
