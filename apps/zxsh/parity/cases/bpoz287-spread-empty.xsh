type Lease = {routers: List[Str]}
pure lease() -> Lease { {routers: ["gateway"]} }
pure count(item: Lease) -> Int { item.routers.len() }
test test_clear {
  let updated = {...lease(), routers: []}
  assert count(updated) == 0
}
