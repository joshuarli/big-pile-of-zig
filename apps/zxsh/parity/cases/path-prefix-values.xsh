type Roots = {root: Path}
pure relative(roots, candidate: Path) -> Bytes {
  let root: Path = roots.root
  if let Ok(suffix) = candidate.strip_prefix(root) { suffix.bytes() } else { candidate.bytes() }
}
let roots: Roots = {root: p"/sys"}
for candidate in [p"/sys/class/net", p"/sys", p"/sysfs", p"/dev/console"] {
  let name = relative(roots, candidate)
  print $name.len()
}
for pair in [
  {base: p".", file: p"./a//b"},
  {base: p".", file: p"a/b"},
  {base: p"/sys", file: p"/sys/a/../b"},
  {base: p"/sys", file: p"/sys/../b"},
  {base: p"/sys", file: p"/sys/./a//b/"},
  {base: p"", file: p"relative"}
] {
  match pair.file.strip_prefix(pair.base) {
    Ok(suffix) => { print ${suffix.display()} }
    Err(failure) => { print $failure.message }
  }
}
