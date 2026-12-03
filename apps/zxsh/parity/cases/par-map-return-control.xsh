error E = Zero : InvalidData
proc calculate(xs: List[Int], jobs: Int) [error] -> Result[List[Int]] {
  xs |> par-map(jobs:) { |x|
    return Err(E.Zero("zero")) when x == 0
    12 / x
  }
}
if let Ok(values) = calculate([2, 3], 2) { print ${values[0]} ${values[1]} }
if let Err(e) = calculate([2, 0, 3], 3) { print ${e.message} }
