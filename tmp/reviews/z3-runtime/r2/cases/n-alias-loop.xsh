var xs: List[List[Int]] = []
var cur = [0]
for n in range(3) {
  cur = [n]
  xs += [cur]
}
let snap = cur
cur = [42]
let rec = {v: snap}
cur = [43]
var m: Map[List[Int]] = {a: cur}
cur = [44]
print (xs[0][0]) (xs[1][0]) (xs[2][0]) (snap[0]) (rec.v[0]) (m["a"][0]) (cur[0])
var grid = [[1]]
var row = grid[0]
row = [7]
grid[0] = [8]
print (row[0]) (grid[0][0])
