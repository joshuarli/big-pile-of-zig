enum Item { Empty, Pair(Int, Str) }
pure label(value: Item) -> Str {
  match value {
    (Pair(1, "x")) => "first",
    Pair(_, "y") => "second",
    Pair(_, _) => "other",
    Empty => "empty",
  }
}
assert label(Pair(1, "x")) == "first"
assert label(Pair(2, "y")) == "second"
assert label(Pair(1, "z")) == "other"
assert label(Empty) == "empty"
print "ok"
