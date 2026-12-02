let prefix = "captured:"
pure decorate(value, suffix: Str = "!") { {value, text: prefix + suffix} }
pure via_alias(value) {
  let action = decorate
  [value] |> map(action)
}
pure present(value: Int?) -> Bool { value != null }
pure rest(value: Str, ...others: List[Str]) -> Str { value }
assert via_alias(7) == [{value: 7, text: "captured:!"}]
assert via_alias("kept") == [{value: "kept", text: "captured:!"}]
assert ([7] |> map(present)) == [true]
assert (["kept"] |> map(rest)) == ["kept"]
