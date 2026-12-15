# Recursion into a proc or pure whose own parameters have defaults and no declared return.
proc walk(n: Int, verbose = false) {
  if n > 0 { walk(n - 1, verbose) }
  if verbose { print "v${n}" }
}
walk(2, verbose: true)
walk(1)
pure fact(n: Int, acc = 1) { if n <= 1 { acc } else { fact(n - 1, acc * n) } }
print "${fact(5)}"
proc loose(x, flag = false) -> Int {
  if x > 0 { return loose(x - 1, flag) }
  if flag { 1 } else { 0 }
}
print "${loose(3, true)} ${loose(2)}"
proc tree(path: Path, depth = 0) {
  let stat = fs.stat(path)?
  print "${depth} ${stat.kind}"
  if depth < 1 { tree(path, depth + 1) }
}
tree(p"/tmp")
