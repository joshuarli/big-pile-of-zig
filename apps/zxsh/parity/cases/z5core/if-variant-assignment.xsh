enum Alias { None, Rename(Str), Link(Str) }
pure pick(marker: Str, name: Str) -> Alias {
  var alias: Alias = .None
  if marker != "" {
    alias = if marker == ">" { .Link(name) } else { .Rename(name) }
  }
  alias
}
for m in ["", ">", "="] {
  match pick(m, "x") {
    None => print "none"
    Rename(n) => print "rename ${n}"
    Link(n) => print "link ${n}"
  }
}
