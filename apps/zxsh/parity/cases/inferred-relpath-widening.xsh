pure relpath_first(flag: Bool, plain: Path, relative: RelPath) {
  var selected = null
  if flag { selected = relative } else { selected = plain }
  selected
}
print ${relpath_first(true, p"plain", "relative")?.display() ?? ""}
print ${relpath_first(false, p"plain", "relative")?.display() ?? ""}
