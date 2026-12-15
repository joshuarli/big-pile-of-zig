type Hop = {ifindex: Int, gateway: Str?}
type Route = {output_ifindex: Int?, gateway: Str?, nexthops: List[Hop]}
type Gw = {ifindex: Int?, gateway: Str?}
pure hops_of(entry: Route) -> List[Gw] {
  let hops = if entry.nexthops.is_empty() {
    [{ifindex: entry.output_ifindex, gateway: entry.gateway}]
  } else {
    [{ifindex: hop.ifindex, gateway: hop.gateway} for hop in entry.nexthops]
  }
  hops
}
for h in hops_of({output_ifindex: null, gateway: "g", nexthops: []}) { print "${h.ifindex ?? -1} ${h.gateway ?? "-"}" }
for h in hops_of({output_ifindex: 2, gateway: null, nexthops: [{ifindex: 3, gateway: null}]}) { print "${h.ifindex ?? -1} ${h.gateway ?? "-"}" }
