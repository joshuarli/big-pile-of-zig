pure identity(value) { value }
pure via_named(value) { [value] |> map(identity) }
pure via_alias(value) {
  let action = identity
  let same = action
  [value] |> map(block: same)
}
let retained: Result[Int, Str] = Err("data")
assert via_named(7) == [7]
assert via_named("kept") == ["kept"]
assert via_alias(retained) == [retained]
assert via_alias("kept") == ["kept"]
