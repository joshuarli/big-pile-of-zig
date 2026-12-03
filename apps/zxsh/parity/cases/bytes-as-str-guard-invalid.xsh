type Sample = {data: Str?}
pure field(row) -> Result[Str] {
  if row.data != null { return row.data[0..1] as Str }
  "none"
}
let input: Sample = {data: "x"}
let _ = field(input)
