proc probe(target: Path) [fs, error] {
  if target.is_dir() { return 1 }
  0
}
let is_dir = probe(p"/nonexistent-zxsh-path")?
