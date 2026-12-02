proc probe(label, target: Path) [fs, io, error] {
  if target.exists() { print $label }
  while target.is_dir() { return 1 }
  0
}
let directory = probe("directory", p"/")?
let file = probe(7, p"/etc/hosts")?
assert directory == 1 and file == 0
assert p"/".is_dir()?
