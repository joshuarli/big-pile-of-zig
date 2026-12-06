error Bad = Zero(message: Str) : InvalidData
proc check(x: Int) [error] -> Result[Int, Bad] {
  return Err(Bad.Zero(message: "zero")) when x == 0
  Ok(x)
}
proc go() [io, error] -> Result[List[Int]] {
  [0] |> par-map(jobs: 2) { |n|
    print f"item {n}"
    check(n)?
  }
}
print "before"
if let Err(e) = go() { print f"failed {e.message}" }
let ys = [5] |> par-map(jobs: 2) { |n|
  print f"fault {n}"
  [1][n]
}
