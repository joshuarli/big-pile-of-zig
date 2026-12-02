proc probe(target: Path) [fs] {
  if target.exists() { return 1 }
  0
}
let _ = probe(p"/")?
