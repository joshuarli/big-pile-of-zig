pure pick(flag: Bool, value: Any) -> Any {
  let result = if flag { value } else { [] }
  result
}
assert json.encode(pick(false, "abc"))? == "[]"
