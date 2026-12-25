# A comprehension yields its items itself, so it may stand in a deferred action.
defer {
  let odd = [v + 1 for v in range(0, 5) if v % 2 == 0]
  print f"{odd.len()} {odd[2]}"
  let pairs = [[w + v for w in [1, 2]].len() for v in range(0, 3)]
  print $pairs.len()
  let named = {v: v.byte_len() for v in ["a", "bc"]}
  print $named.len()
}
proc clean() {
  errdefer { print f"{[v for v in "abc"].len()}" }
  defer { print f"{[v.parse_int()? for v in ["1", "x"]].len()}" }
  print "body"
}
stream items() -> Stream[Int] {
  defer { print f"{[v for v in [1, 2, 3]].len()}" }
  yield 1
}
for item in items() { print $item }
clean()
