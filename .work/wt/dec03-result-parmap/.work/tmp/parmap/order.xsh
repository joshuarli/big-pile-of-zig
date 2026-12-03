pure rows(jobs: Int, base: Int) -> List[Int] {
  [4, 2, 8, 0, 6] |> par-map(jobs: jobs) { |x|
    var y = x + base
    y += 1
    y
  }
}
let output = rows(3, 10)
print output[0] output[1] output[2] output[3] output[4]
