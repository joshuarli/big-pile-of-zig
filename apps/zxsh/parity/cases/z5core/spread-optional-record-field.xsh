type V4 = {broadcast: Str?, local: Str, prefix: Int}
type If = {name: Str, ipv4: V4?, tags: List[Str]}
pure base(name: Str) -> If { {name: name, ipv4: null, tags: []} }
pure show(i: If) -> Str { if let v = i.ipv4 { f"{i.name} {v.local}/{v.prefix}" } else { f"{i.name} -" } }
let plain = {...base("d0"), ipv4: {local: "192.0.2.1", prefix: 24, broadcast: "b"}, tags: ["a"]}
print (show(plain))
print (show(base("d1")))
