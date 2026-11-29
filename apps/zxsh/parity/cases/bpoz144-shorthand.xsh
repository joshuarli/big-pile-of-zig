let root = 3
let source = 4
let r = {root, source}
assert r.root == 3
assert r.source == 4
let mixed = {root, other: 1}
assert mixed.root == 3
assert mixed.other == 1
print "ok"
