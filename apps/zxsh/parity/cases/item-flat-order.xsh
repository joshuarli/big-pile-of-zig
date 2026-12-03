proc expand(n: Int) -> Result[List[Int]] { print f"expand {n}"; [n, n + 10] }
proc keep(n: Int) -> Result[Bool] { print f"keep {n}"; n != 11 }
proc emit(n: Int) -> Result[Int] { print f"emit {n}"; n * 2 }
let values = [1, 2] |> flat-map { |n| expand(n)? } |> where { |n| keep(n)? } |> map { |n| emit(n)? }
assert values == [2, 4, 24]
assert ([1, 2] |> where . > 1 |> flat-map { |n| [n, n + 1] } |> flat-map { |n| [n, n * 10] } |> where . > 2) == [20, 3, 30]
assert [1, 2] |> flat-map { |n| [n, n + 10] } |> any . == 11
