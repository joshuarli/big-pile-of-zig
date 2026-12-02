proc increment(value: Int) -> Int { value + 1 }
let next = increment
proc bounded() [] -> List[Int] { [1, 2] |> map(next) }
assert bounded() == [2, 3]
proc checked(value: Int) -> Result[Int, Str] { if value == 2 { Err("two") } else { Ok(value) } }
let results = [1, 2] |> map(checked)
let expected: Result[Int, Str] = Err("two")
assert results[1] == expected
