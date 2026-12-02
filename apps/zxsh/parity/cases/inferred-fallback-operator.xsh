pure fallback(value) {
  let _ = value ?? 0
  value + 1
}
let _ = fallback(7)
