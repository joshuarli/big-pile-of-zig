pure keep(value: Int, allow: Bool) -> Int { assert allow; value }
let bad = try { keep(7,false) }
assert bad is Err(_)
assert keep(7,true) == 7
