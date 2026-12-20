type Sources = {cargo: Str?, npm: Str?}
pure set_source(current: Sources, npm: Bool, source: Str) -> Sources? {
  if npm { {...current, npm: source} } else { {...current, cargo: source} }
}
let current = Sources(cargo: null, npm: null)
assert set_source(current, false, "here") == Sources(cargo: "here", npm: null)
