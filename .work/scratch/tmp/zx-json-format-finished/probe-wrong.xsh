pure parts(name: Str, opt: Int?) -> List[Str?] {
  let values = [name, opt]
  values
}
assert parts("a", null)[1] == null
