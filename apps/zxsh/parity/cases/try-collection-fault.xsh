var out: List[Int] = []
let result: Result[List[Int]] = try {
  out += [7]
  out += [10 / item for item in [2, 0, 1]]
  out
}
let _ = result
