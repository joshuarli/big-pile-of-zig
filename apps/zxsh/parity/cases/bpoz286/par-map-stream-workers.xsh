stream values() [] -> Stream[Int] {
  defer { print "close" }
  print "pull"
  yield 1
  yield 2
  yield 3
}
proc workers() [] -> Int { print "jobs"; 2 }
let mapped = values() |> par-map(jobs: workers()) { |item| item * 2 } |> collect()
print ${mapped[0]} ${mapped[1]} ${mapped[2]}
