proc never(root: Path) -> Bool { root.name() == "never" }

proc kinds(root: Path, log: Path) [fs, error] {
  let chosen = fs.metadata(if never(root) { root } else { log })?.kind
  let matched = fs.exists(match never(root) { true => root, false => log })?
  print $chosen $matched
}

kinds(p"a", p"b")
