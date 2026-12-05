enum Msg { Words(List[Str]), Empty }
proc show(m: Any) [io] {
  match m {
    Words(["hi", who]) => print f"hello {who}"
    Empty => print "empty"
    else => print "else"
  }
}
show(Words(["hi", "bob"]))
show(Words(["yo", "bob"]))
show(Empty)
show(3)
