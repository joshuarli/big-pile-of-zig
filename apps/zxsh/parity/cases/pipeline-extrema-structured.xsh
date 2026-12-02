let ordered = [{value: 3}, {value: 1}]
assert ordered |> min()? == {value: 1}
assert ordered |> max()? == {value: 3}
let nested = [[9], [1]]
assert nested |> min()? == [9]
assert nested |> max()? == [1]
let err: Result[Int, Str] = Err("retained")
let ok: Result[Int, Str] = Ok(4)
let values = [err, ok]
assert values |> min()? == err
assert values |> max()? == ok
let shaped = [{z: 1, a: {depth: 9}}, {a: {depth: 3}, z: 9}]
assert shaped |> min()? == {a: {depth: 3}, z: 9}
pure box(value: Result[Int, Str]) -> Result[Result[Int, Str]] { Ok(value) }
let selected = values |> min()
assert selected == box(err)
