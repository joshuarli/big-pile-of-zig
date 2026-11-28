# Anonymous records (SPEC 4.5): literals, field access, equality, and
# fields stored in sorted order whatever order they are written in.
let r = {name: "a", count: 2}
print $r.name ${r.count + 1} f"{r.name}"
assert r == {count: 2, name: "a"}
let nested = {a: [1, 2], b: {c: "x"}}
print ${nested.a[1]} $nested.b.c
let rows = [{k: "a", v: 1}, {k: "b", v: 2}]
var sum = 0
for row in rows {
  print $row.k ${row.v}
  sum += row.v
}
let copy = rows
assert copy == rows
let order = {second: print_count(), first: print_count()}
print ${order.first} ${order.second} $sum
proc print_count() -> Int {
  print "evaluated"
  1
}
assert nested.b == {c: "y"}
