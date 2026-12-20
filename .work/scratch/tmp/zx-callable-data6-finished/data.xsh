pure first(value: Int) -> Int { value + 1 }
pure second(value: Int) -> Int { value + 2 }
let alias = first
let table = map.empty().set("run", alias)
let a = table.get("run")?
let old = a
let replacement = table.set("run", second)
let b = replacement.get("run")?
assert a(1) == 2
assert old(2) == 3
assert b(value: 1) == 3
assert table.get("missing") is Err(_)
print "ok"
