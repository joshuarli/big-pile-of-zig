type V4 = {broadcast: Str?, local: Str}
type C = {rx: Int}
type If = {name: Str, counters: C?, ipv4: V4?}
pure show(i: If) -> Str { if let v = i.ipv4 { f"{i.name} {v.local} {v.broadcast ?? "-"} {i.counters?.rx ?? 0}" } else { f"{i.name} none" } }
let lo = {name: "lo", counters: null, ipv4: {local: "127.0.0.1", broadcast: null}}
print (show(lo))
