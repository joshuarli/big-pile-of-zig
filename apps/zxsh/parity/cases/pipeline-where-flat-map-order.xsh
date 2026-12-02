proc tick(value: Int) -> Result[Int] { print f"map {value}"; value }
proc keep(value: Int) -> Result[Bool] { print f"where {value}"; value != 2 }
proc expand(value: Int) -> Result[List[Int]] { print f"flat-map {value}"; [value, value] }
let rows = [1, 2, 3] |> map { |item| tick(item)? } |> where { |item| keep(item)? } |> flat-map { |item| expand(item)? }
assert rows == [1, 1, 3, 3]
pure mapped(value) { [value, value] |> map { |item| item } |> where { |item| true } |> flat-map { |item| [item] } }
assert mapped(7) == [7, 7]
assert mapped("kept") == ["kept", "kept"]
