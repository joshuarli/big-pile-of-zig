let m: Map[Bool, Int] = {[true]: 1, [false]: 2}
print ${m.get(true)?}
let n: Map[Duration, Int] = {[1s]: 1}
print ${n.len()}
let o: Map[Bytes, Int] = {[b"a"]: 1}
print ${o.len()}
let f = {[1.5]: 1}
