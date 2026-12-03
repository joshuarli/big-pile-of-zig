error Stop = Bad(message: Str)
proc choose() [error] -> Result[List[Int]] {
  [1, 2] |> par-map(jobs: 2) { |x|
    if x == 1 {
      defer { assert false, "cleanup failed" }
      return Err(Stop.Bad(message: "primary"))
    }
    x
  }
}
let result = choose()?
print $result.len()
