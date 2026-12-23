type Holder = {m: Map[Str, Int], s: Set[Str], l: List[Int]}
var gm: Map[Str, Int] = {}
var gs: Set[Str] = set.empty()
var gl: List[Int] = []

proc noisy(k: Str) -> Str { gm = gm.set("noise", 99); gs = gs.add("noise"); k }

proc locals() {
  var m: Map[Str, Int] = {}
  var s: Set[Str] = set.empty()
  var l: List[Int] = []
  for i in range(40) { m = m.set(f"k{i * 7 % 40}", i); s = s.add(f"k{i * 7 % 40}"); l = l.push(i) }
  let am = m
  let as_ = s
  let al = l
  let h: Holder = {m, s, l}
  let lazy = [0] |> map { |n| m.len() + s.len() + l.len() + n }
  m = m.set("new", 1)
  s = s.add("new")
  l = l.push(100)
  m["k3"] = -3
  print (am.len()) (as_.len()) (al.len()) (h.m.len()) (h.s.len()) (h.l.len()) (m.len()) (s.len()) (l.len())
  print (am.get("k3")?) (m.get("k3")?) (h.m.get("k3")?) (json.encode(lazy |> collect())?)
  var turns = 0
  for e in m { m = m.set(f"{e.key}-again", e.value); turns += 1 }
  for e in s { s = s.add(f"{e}-again"); turns += 1 }
  for e in l { l = l.push(e); turns += 1 }
  print (turns) (m.len()) (s.len()) (l.len())
  for e in m { print (e.key) (e.value) }
  print (s.to_list().join(","))
  m = m.set("k1", 5).set("k2", 6)
  m = m.set("k1", { m = m.set("inner", 1); 7 })
  print (m.get("k1")?) ("inner" in m)
}
locals()

for i in range(40) { gm = gm.set(f"k{i * 7 % 40}", i); gs = gs.add(f"k{i * 7 % 40}"); gl = gl.push(i) }
let am = gm
let as_ = gs
let al = gl
let h: Holder = {m: gm, s: gs, l: gl}
gm = gm.set("new", 1)
gm["newer"] = 2
gm["k3"] = -3
gs = gs.add("new")
gl = gl.push(100)
print (am.len()) (as_.len()) (al.len()) (h.m.len()) (h.s.len()) (h.l.len()) (gm.len()) (gs.len()) (gl.len())
print (am.get("k3")?) (gm.get("k3")?) (h.m.get("k3")?)
var turns = 0
for e in gm { gm = gm.set(f"{e.key}-again", e.value); turns += 1 }
for e in gs { gs = gs.add(f"{e}-again"); turns += 1 }
for e in gl { gl = gl.push(e); turns += 1 }
print (turns) (gm.len()) (gs.len()) (gl.len())
gm = gm.set(noisy("x"), 1)
print ("noise" in gm) ("x" in gm)
gs = gs.add(noisy("y"))
print ("noise" in gs) ("y" in gs)
gm[noisy("z")] = 4
print ("noise" in gm) ("z" in gm)
for e in gm { print (e.key) (e.value) }
print (gs.to_list().join(","))
let got = [1, 2, 3, 4] |> par-map(jobs: 4) { |i|
  var own = gm
  own = own.set("task", i)
  own[f"task{i}"] = i
  own.len() + own.get("task")?
} |> collect()
print (json.encode(got)?) (gm.len()) ("task" in gm)
var groups: Map[Str, List[Int]] = {}
for i in range(100) { groups = groups.push(f"g{i % 5}", i) }
let g0 = groups.get("g0")?
groups = groups.push("g0", -1)
let copy = groups
groups = groups.push("g0", -2)
print (g0.len()) (copy.get("g0")?.len()) (groups.get("g0")?.len()) (groups.len())
