# A structural record type accepts a record with more fields, which keeps them.
type M = {kind: Str, mode: Int}
proc show(m: M) { print "${m.kind} ${m.mode.bit_and(0)}" }
pure pick(m: M) -> Int { m.mode.bit_and(0) }
proc enc(m: M) -> Result[Str] { json.encode(m)? }
let s = fs.stat(p"/tmp")?
show(s)
print "${pick(s)}"
let r = {kind: "x", mode: 3, extra: true}
show(r)
let n: M = r
print "${n.kind} ${enc(r) ?? "e"}"
var v: M = {kind: "a", mode: 1}
v = r
print "${v.mode}"
let ms: List[M] = [r]
print "${ms[0].kind}"
let a: M = {kind: "x", mode: 3}
print "${a == n} ${n == a}"
let u = {...n, mode: 9}
print "${enc(u) ?? "e"}"
let {kind, mode} = n
print "${kind} ${mode}"
proc back(m: M) -> M { m }
print "${enc(back(r)) ?? "e"}"
