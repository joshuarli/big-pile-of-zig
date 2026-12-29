let values = [{name: "item", count: 3}]
let selected = match values { [{name, count} as entry] as all => { assert all[0].name == name; assert entry.count == count; count }, else => 0 }
assert selected == 3
print "ok"
