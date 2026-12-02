pure first(value) {
  let _ = value ?? ""
  value.byte_at(0) ?? -1
}
let _ = first("present")
