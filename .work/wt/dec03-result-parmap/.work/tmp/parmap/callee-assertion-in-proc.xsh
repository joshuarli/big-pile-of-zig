proc check(n: Int) [error] -> Int {
  assert n != 0
  n
}
proc rows() [error] -> List[Int] { [1, 0] |> par-map(jobs: 2) { |x| check(x) } }
let result = rows()
print result[0]
