var xs: List[List[Int]] = []
var cur = [0]
for n in range(3) {
  cur = [n]
  xs.push(cur)
}
let snap = cur
cur = [42]
let rec = {v: snap}
cur = [43]
var m: Map[List[Int]] = {a: cur}
cur = [44]
print $xs (snap[0]) (rec.v[0]) (m["a"][0]) (cur[0])
