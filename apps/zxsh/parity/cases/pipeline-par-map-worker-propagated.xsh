error Oops = Bad : InvalidData
proc obtain(x: Int) [error] -> Result[Int] {
  if x == 0 { return Err(Oops.Bad("zero")) }
  x
}
proc check(x: Int) [error] -> Int {
  obtain(x)?
}
let rows = [1, 0] |> par-map(jobs: 2) { |x| check(x) }
print rows[0]
