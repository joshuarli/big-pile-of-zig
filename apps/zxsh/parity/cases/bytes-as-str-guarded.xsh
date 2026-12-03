type Sample = {data: Bytes?}
pure length(value: Bytes) -> Int { value.len() }
pure field(row) -> Result[Str] {
  if row.data != null {
    let text = row.data[0..1] as Str
    let _ = length(row.data)
    return text
  }
  "none"
}
let present: Sample = {data: b"abc"}
let absent: Sample = {data: null}
assert field(present)? == "a"
assert field(absent)? == "none"
