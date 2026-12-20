proc make(directory: Path) [fs] -> Bool {
  directory.mkdir()
  true
}
