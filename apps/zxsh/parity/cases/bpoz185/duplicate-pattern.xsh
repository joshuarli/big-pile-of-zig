enum Event { Pair(Int, Int) }
match Pair(1, 2) {
  Pair(x, x) => print $x
}
