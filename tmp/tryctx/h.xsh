proc pick(p: Path) [fs, error] -> Result[Path] { Ok(p) }
proc never(root: Path) -> Bool { root.name() == "never" }
proc f(root: Path, log: Path) [fs, error] {
  let kind = pick(if never(root) { root } else { log })?.name()
  print $kind
}
f(p"a", p"b")
