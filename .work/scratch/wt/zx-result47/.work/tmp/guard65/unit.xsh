proc noop() [] -> Unit { return }
proc nope() [] -> Bool {
  guard let _ = noop() else { return false }
  true
}
