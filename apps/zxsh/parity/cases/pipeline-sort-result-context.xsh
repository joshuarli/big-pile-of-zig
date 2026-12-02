type Row = {name: Str, revision: Str?, value: Any}

pure ordered(value: Any) -> List[Row] {
  var rows = []
  for name in ["b", "a"] {
    rows += [{name, revision: null, value}]
  }
  rows |> sort-by { {name: .name} }
}

let rows = ordered("kept")
assert rows[0].name == "a"
assert rows[1].name == "b"
assert rows[0].revision == null
assert rows[1].value.require(Str)? == "kept"
