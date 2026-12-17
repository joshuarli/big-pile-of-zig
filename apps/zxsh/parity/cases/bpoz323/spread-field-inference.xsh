type Entry = {routers: List[Int], name: Str}
type Device = {name: Str, slot: Entry?}

proc base_entry() -> Entry { {routers: [1, 2], name: "a"} }
proc base_device() -> Device { {name: "eth", slot: base_entry()} }
proc take_entry(item: Entry) -> Int { item.routers.len() }
proc take_device(item: Device) -> Int {
  let entry = item.slot ?? base_entry()
  entry.routers.len()
}
proc empty_list(flag: Bool) -> List[Int]? { if flag { [] } else { null } }

proc main() {
  let entry = {...base_entry(), routers: []}
  assert take_entry(entry) == 0
  let device = {...base_device(), slot: {...base_entry(), routers: []}}
  assert take_device(device) == 0
  assert empty_list(false) == null
  assert empty_list(true) == []
  print "ok"
}
