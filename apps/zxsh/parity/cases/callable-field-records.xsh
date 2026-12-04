type Scale = pure(value: Int) -> Int
type Holder = {op: Scale, label: Str}
pure first(value: Int) -> Int { value + 1 }
pure second(value: Int) -> Int { value + 2 }
let a: Holder = {op: first, label: "x"}
let b: Holder = {op: second, label: "x"}
let c = {...a, label: "y"}
print ${a == b} ${a == a} $c.label ${c.op(1)}
let f = a.op
print ${f(5)}
pure apply(h: Holder, v: Int) -> Int { h.op(v) }
print ${apply(b, 5)}
