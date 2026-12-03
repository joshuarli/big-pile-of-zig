error Oops = Bad : InvalidData
proc obtain(x: Int) [error] -> Result[Int] {
  if x == 0 { return Err(Oops.Bad("zero")) }
  x
}
proc check(x: Int) [error] -> Int {
  obtain(x)?
}
proc outer(x: Int) [error] -> Int { check(x) }
let rows = [1, 0] |> par-map(jobs: 2) { |x| outer(x) }
print rows[0]
