var scoped: Map[Str, Int] = {}
cd (p"/") {
  scoped = scoped.set("a", 1)
  scoped["b"] = 2
}
env ({ZZ: "1"}) { scoped = scoped.set("c", 1) }
proc inside() {
  var m: Map[Str, Int] = {}
  m = m.set("a", 1)
  cd (p"/") {
    m = m.set("b", 2)
    m["c"] = 3
    if "b" in m { m["b"] = m["b"] + 1 }
  }
  print (json.encode(m)?)
}
inside()
print (json.encode(scoped)?)

var units: Set[UInt] = set.empty()
var labels: Map[UInt, Str] = {}
let k: UInt = 3
units = units.add(k).add(k)
units = units.add(k)
labels = labels.set(k, "a")
labels = labels.set(k, "b")
print (units.len()) (labels.len()) (k in units) (k in labels) (labels.get(k)?)

var kept: Map[Str, Int] = {a: 1}
proc bad() -> Result[Int] { fail "no" }
proc stops() -> Result[Unit] {
  kept = kept.set("b", 2)
  kept = kept.set("c", bad()?)
  Ok()
}
match stops() { 
  Ok(_) => { print "ok" }
  Err(e) => { print (e.message) }
}
print (json.encode(kept)?)
proc unwinds() -> Result[Unit] {
  var m: Map[Str, Int] = {a: 1}
  defer { print (json.encode(m)?) }
  m = m.set("b", 2)
  m = m.set("c", bad()?)
  Ok()
}
match unwinds() { 
  Ok(_) => { print "ok" }
  Err(e) => { print (e.message) }
}

type Row = {name: Str, tags: Map[Str, Int]}
var counts: Map[Str, Int] = {}
var seen: Set[Str] = set.empty()
var order: List[Str] = []
proc count(word: Str) -> Int {
  if word in counts { counts[word] = counts[word] + 1 } else { counts[word] = 1 }
  if !(word in seen) { seen = seen.add(word); order = order.push(word) }
  counts.get(word) ?? 0
}
for w in ["b", "a", "b", "c", "a", "b"] { print (count(w)) (counts.len()) (order.len()) }
let before = counts
counts = counts.set("total", counts.len() + (counts.get("b") ?? 0))
let row: Row = {name: "x", tags: counts}
if "a" in counts { counts = counts.set("a", 100) }
print (json.encode(before)?) (json.encode(row.tags)?) (json.encode(counts)?)
proc bump(k: Str) -> Str { counts[k] = 0; k }
print (counts.get(bump("a"))?) (counts[bump("b")]) (counts["c"]) (bump("c") in counts) (counts["c"])
order = order.push(order[0]).push(order[-1])
print (order.join(" ")) (order.get(1)?) (order.len())
print (counts.get("nope") ?? -1) ("nope" in counts) ("nope" not in seen)
let nested: Map[Str, Map[Str, Int]] = {}
var deep = nested
for i in range(6) {
  let k = f"k{i % 2}"
  var one = deep.get(k) ?? {}
  one[f"{i}"] = i
  deep[k] = one
}
print (json.encode(deep)?) (nested.len())

var self_map: Map[Str, Any] = {}
self_map = self_map.set("a", 1)
self_map = self_map.set("self", self_map)
self_map["again"] = self_map
print (json.encode(self_map)?)
var self_list: List[Any] = [1]
self_list = self_list.push(self_list)
self_list = self_list.push(self_list)
print (json.encode(self_list)?)
proc looped() { 
 var self_map: Map[Str, Any] = {}
 self_map = self_map.set("a", 1)
 self_map = self_map.set("self", self_map)
 self_map["again"] = self_map
 var self_list: List[Any] = [1]
 self_list = self_list.push(self_list)
 self_list = self_list.push(self_list)
 print (json.encode(self_map)?) (json.encode(self_list)?)
}
looped()

let ks: Set[Str] = set.from(["b", "a", "zz", ""])
let ps: Set[Int] = set.from([5, -3, 9, 0])
let ds: Set[Duration] = set.from([5s, 1ms])
let bs: Set[Bool] = set.from([true])
let ph: Set[Path] = set.from([p"/a", p"/b/c"])
for k in ["a", "b", "zz", "", "c", "z"] { print (k in ks) (k not in ks) }
for k in [5, -3, 9, 0, 1, -4, 10] { print (k in ps) }
print (5s in ds) (5000ms in ds) (1s in ds) (true in bs) (false in bs) (p"/a" in ph) (p"/b" in ph)
var keyed: Map[Str, Int] = {}
for i in range(100) { keyed = keyed.set(f"k{i}", i) }
print ("k5" in keyed) ("k100" in keyed)
let erased: Any = keyed
print (json.encode(erased)?.byte_len())
let none: Set[Str] = set.empty()
print ("a" in none)
let mixed: List[Any] = [1, "a", 2.5]
print ("a" in mixed) (1 in mixed) (2 in mixed)
