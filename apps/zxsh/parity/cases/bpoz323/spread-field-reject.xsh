type Entry = {routers: List[Int], name: Str}
proc base() -> Entry { {routers: [1, 2], name: "a"} }
proc main() {
  let entry = {...base(), routers: []}
  assert entry.routers == []
  print "ok"
}
