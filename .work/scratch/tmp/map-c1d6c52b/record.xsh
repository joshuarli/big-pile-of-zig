type Spec = {interpreter: Str?, needed: List[Str], soname: Str?}
pure parsed(spec: Spec) -> Int { spec.needed.len() }
test accepts {
  let static_tool = {interpreter: null, needed: [], soname: null}
  assert parsed(static_tool) == 0
}
