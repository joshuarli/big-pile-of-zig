let root = p"inputs/glob"
for pat in ["*.txt", ".*.txt", "[ab].txt", "?.md", "src/*", "*/lib.txt", "**/*.txt", "nope*"] {
  let found = root.glob(pat)? |> map .relative_to(root).display() |> sort |> collect()
  print $pat (json.encode(found)?)
}
print "rglob" (json.encode(root.rglob("*.txt")? |> map .relative_to(root).display() |> sort |> collect())?)
print "recursive" (json.encode(root.glob("deep/*.txt")? |> map .relative_to(root).display() |> sort |> collect())?)
print "literal-symlink" (json.encode(root.glob("link/*.txt")? |> map .relative_to(root).display() |> sort |> collect())?)
print "recursive-symlink" (json.encode(root.rglob("lib.txt")? |> map .relative_to(root).display() |> sort |> collect())?)
match root.glob("") {
  Err(error) => print "empty" $error.message
  else => print "empty" "unexpected"
}
match root.rglob("/etc/*") {
  Err(error) => print "absolute" $error.message
  else => print "absolute" "unexpected"
}
