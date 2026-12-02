type Row = {value: Str?}
pure size(row) { row.value.byte_len() }
pure read(row: Row) -> Int {
  if row.value != null { let _ = size(row) }
  size(row)
}
