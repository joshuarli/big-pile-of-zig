enum Key { Up, Down, Text(Str) }
pure f(k: Key) -> Int {
  match k {
    Up | .Text("k") => 1
    Down | .Text("j") => 2
    Text("x") => 3
    else => 0
  }
}
print (f(Up)) (f(Text("k"))) (f(Text("j"))) (f(Down)) (f(Text("x"))) (f(Text("z")))
