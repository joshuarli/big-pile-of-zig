enum Event { OnStart(Int), OnTick }
type Probe = {name: Str, event: Event}

proc events() -> Result[List[Probe]] {
  [{name: "start", event: .OnStart(4)}, {name: "tick", event: .OnTick}]
}

let probes = events()?
assert probes[0].event == OnStart(4)
assert probes[1].event == OnTick
