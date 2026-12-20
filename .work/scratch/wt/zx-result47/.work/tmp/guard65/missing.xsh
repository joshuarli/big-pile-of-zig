proc make(directory: Path) [] -> Bool {
  guard let _ = directory.mkdir() else { return false }
  true
}
