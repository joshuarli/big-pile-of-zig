# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:532-555: fs.walk streams the root and then every entry, honoring gitignore, hidden and stat.
p"tree".mkdir()
p"tree/sub".mkdir()
p"tree/sub/deep".mkdir()
p"tree/keep.txt".write("keep")
p"tree/sub/note.md".write("n")
p"tree/.hidden".write("h")
p"tree/.gitignore".write("ign*\n")
p"tree/ignored".write("i")
p"tree/sub/link".symlink(to: p"../keep.txt")
p"alias".symlink(to: p"tree/sub")

proc show(label: Str, entries: List[FsEntry]) {
  let lines = entries |> map { |e| f"{e.name} {e.kind} {e.ext}" } |> sort()
  print f"{label}: {lines.join(", ")}"
}

show("default", fs.walk(p"tree")? |> collect())
show("all", fs.walk(p"tree", gitignore: false, hidden: true)? |> collect())
for e in fs.walk(p"tree/sub", stat: false)? {
  print f"unstatted {e.name} {e.kind}"
}
show("file", fs.walk(p"tree/keep.txt")? |> collect())
show("alias", fs.walk(p"alias")? |> collect())
let root = (fs.walk(p"tree")? |> collect())[0]
print f"{root.name} {root.kind}"
var total = 0
for e in fs.walk(p"tree")? {
  if e.kind == "file" {
    total += e.size
  }
}
print $total
