use kinds as k
pure cost(value: k.Kind, strict: Bool) -> Int {
  match value {
    (k.File) as first if strict and first == k.File => 0,
    k.File as _whole => 1,
    (k.Binary) => 2,
    k.Tree(_) => 3,
  }
}
assert cost(k.File, true) == 0
assert cost(k.File, false) == 1
assert cost(k.Binary, false) == 2
assert cost(k.Tree(3), false) == 3
print "ok"
