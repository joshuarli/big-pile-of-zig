pure parts(name: Str, opt: Str?) -> List[Str?] {
  let values = [name, opt]
  values
}
assert parts("a", null)[1] == null
