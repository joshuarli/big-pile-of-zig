# Origin: BPOZ-307, XSH 2c92eebef: core/tsort.xsh updates large lists and maps in loops; updates keep value semantics.
pure show(values: List[Int]) -> Str {
  [f"{value}" for value in values].join(",")
}

var a = [1, 2]
var b = a
a += [3]
a[0] = 9
print f"{show(a)} {show(b)}"

var xs = [1, 2]
xs += xs
xs[1] = 5
print show(xs)

var rows: List[List[Int]] = [[], [1]]
let kept = rows[1]
rows[1] += [2]
rows[0] += [7]
print f"{show(rows[0])} {show(rows[1])} {show(kept)}"

var m: Map[Str, Int] = {}
for index in range(200) {
  m[f"k{index}"] = index
}
let snapshot = m
m["k5"] = 500
m["new"] = -1
print f"{m.len()} {snapshot.len()} {m.get("k5") ?? -9} {snapshot.get("k5") ?? -9} {m.get("k199") ?? -9} {m.get("absent") ?? -9}"
print f"{"k150" in m} {"nope" in m} {"new" in snapshot}"
let shrunk = m.remove("k10")
print f"{shrunk.len()} {"k10" in shrunk} {"k10" in m} {shrunk.get("k11") ?? -9}"
print f"{m.keys()[0]} {m.keys()[199]} {m.keys()[200]}"

var counts: Map[Int, Int] = {}
for index in range(300) {
  let key = index % 97
  counts[key] = (counts.get(key) ?? 0) + 1
}
print f"{counts.len()} {counts.get(0) ?? -9} {counts.get(96) ?? -9} {counts.keys()[3]}"

var state: List[Int] = [0 for _ in range(100)]
let before = state
for index in range(100) {
  state[index] = index * 2
}
print f"{state[99]} {before[99]} {state.len()}"
