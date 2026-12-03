pure pair(n: Int) -> List[Int] { [n, n + 1] }
pure keep(n: Int) -> Bool { n > 1 }
stream source() [io, error] -> Stream[Int] {
  defer { print "closed" }
  for n in [1, 4, 9] { print f"pulled {n}"; yield n }
}
for n in source() |> flat-map(pair) |> where { |item| keep(item) } {
  defer { print f"leave {n}" }
  if n == 2 { continue }
  print f"got {n}"
  break
}
