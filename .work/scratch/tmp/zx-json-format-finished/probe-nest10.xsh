type Migration = {name: Str, command: Str?}
pure plan(n: Int) -> Migration? {
  let action: Migration? = if n == 0 { {name: "a", command: "run"} } else if n == 1 { {name: "b", command: null} } else { null }
  action
}
assert plan(1) != null
assert plan(2) == null
