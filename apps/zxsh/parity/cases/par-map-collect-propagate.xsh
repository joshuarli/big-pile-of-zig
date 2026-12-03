error E = Zero : InvalidData
proc checked(x: Int) [error] -> Result[Int] {
  if x == 0 { Err(E.Zero("zero")) } else { Ok(12 / x) }
}
proc divide(xs: List[Int], jobs: Int) [error] -> Result[List[Int]] {
  xs |> par-map(jobs:) { |x| checked(x)? } |> collect()
}
if let Ok(values) = divide([2, 3], 2) { print ${values[0]} ${values[1]} }
if let Err(e) = divide([2, 0, 3], 3) { print ${e.message} }
