pure least(values: List[Int]) -> Result[Int] { values |> min() }
pure greatest(values: List[Str]) -> Result[Str] { values |> max }
pure singleton(value) { [value] |> min() }
assert least([7, -1, 2])? == -1
assert greatest(["first", "middle", "z"])? == "z"
assert singleton(3.5)? == 3.5
assert singleton(p"/example")? == p"/example"
let wrapped = [true, false] |> min()
assert wrapped? == false
assert [9.0, 1.0] |> min()? == 1.0
assert [1s, 9s] |> max()? == 9s
