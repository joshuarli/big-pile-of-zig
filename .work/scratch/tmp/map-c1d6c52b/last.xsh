type Spec = {interpreter: Str?, needed: List[Str], soname: Str}
pure parsed(spec: Spec) -> Int { spec.needed.len() }
pure sample() -> Int {
  let static_tool = {interpreter: null, needed: [], soname: null}
  parsed(static_tool)
}
assert sample() == 0
