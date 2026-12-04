pure items(flag: Bool, empty: Bool, fallback: List[Int]?) -> List[Int]? {
  let selected = if flag { fallback } else {
    if empty { [] } else { fallback }
  }
  selected
}
assert (items(false, true, null)?.len() ?? -1) == 0
assert (items(true, false, null)?.len() ?? -1) == -1
assert (items(true, false, [3])?.len() ?? -1) == 1
