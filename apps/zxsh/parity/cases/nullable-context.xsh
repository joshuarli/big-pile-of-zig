pure values(flag: Bool) -> List[Str]? {
  return [] unless flag
  ["ok"]
}
assert values(false) == []
pure select_value(flag: Bool, value: Any) -> Result[Bool?] {
  let archived: Bool? = if flag { true } else { value.require()? }
  Ok(archived)
}
assert select_value(false, false)? == false
assert select_value(true, 1)? == true
assert select_value(false, null)? == null
assert (1 ?? 2)? == 1
