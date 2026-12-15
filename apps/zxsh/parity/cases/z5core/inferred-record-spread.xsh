type V4 = {local: Str, prefix: Int}
type Iface = {name: Str, index: Int, counters: Int?, ipv4: V4?, ipv6: List[Str]}
proc collect_ifaces(names: List[Str]) -> List[Iface] {
  var found: List[Iface] = []
  for name in names {
    var labels: List[Iface] = []
    let base = {name: name, index: name.byte_len(), counters: 7, ipv4: null, ipv6: []}
    let entry = {local: "10.0.0.1", prefix: 24}
    if name.byte_len() > 2 { labels += [{...base, name: f"{name}:1", counters: null, ipv4: entry}] }
    found += [{...base, ipv6: ["fe80::1"]}]
    found += labels
  }
  found
}
for i in collect_ifaces(["lo", "eth0"]) {
  print "${i.name} ${i.index} ${i.counters ?? -1} ${i.ipv4?.local ?? "-"} ${i.ipv6.len()}"
}
