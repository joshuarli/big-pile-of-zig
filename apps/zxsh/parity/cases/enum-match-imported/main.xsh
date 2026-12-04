use kinds as k
pure label(kind: k.Kind) -> Str {
  let short = match kind {
    k.File => "file",
    k.Tree(_) | .Binary => "other",
  }
  match kind {
    k.File => return f"{short} file"
    k.Binary => return f"{short} binary"
    k.Tree(depth) => return f"{short} tree {depth}"
  }
}
print label(k.File)
print label(k.Binary)
print label(k.Tree(2))
