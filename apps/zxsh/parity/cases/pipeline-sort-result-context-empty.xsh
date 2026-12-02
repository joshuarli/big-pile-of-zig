type Row = {name: Str, revision: Str?}

proc ordered(add: Bool) -> Result[List[Row]] {
  var rows = []
  if add {
    rows += [{name: "row", revision: null}]
  }
  rows |> sort-by .name
}

assert ordered(false)? == []
let rows = ordered(true)?
assert rows.len() == 1
assert rows[0].name == "row"
assert rows[0].revision == null
