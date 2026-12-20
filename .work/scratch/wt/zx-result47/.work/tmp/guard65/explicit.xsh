proc make(directory: Path) [fs] -> Bool {
  guard let Ok(_) = directory.mkdir() else { return false }
  true
}
