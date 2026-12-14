proc never(root: Path) -> Bool { root.name() == "never" }
proc f(root: Path, log: Path) [fs, error] {
  let kind = fs.metadata(log)?.kind
  print $kind
}
f(p"a", p"b")
