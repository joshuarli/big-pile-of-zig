var checks = 0
pure read() -> Int { checks }
proc observed() -> List[Int] {
  checks += 1
  [1, 2, 3] |> par-map(jobs: 2) { |item| read() } |> collect()
}
let rows = observed()
print f"rows:{rows[0]},{rows[1]},{rows[2]}"
print f"checks:{checks}"
