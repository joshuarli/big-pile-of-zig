var total = 0
let m: Map[Int] = {a: 1, b: 2}
for {key, value} in m { total = total + value }
print $total
let n = {...m, c: 3}
print ${n.len()} ${m.len()}
