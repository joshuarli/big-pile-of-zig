let rows = try run.stream --text printf "%s\n" alpha beta gamma
assert rows is Ok(_)
let lines = rows |> drop(1) |> take(1)
assert lines[0] == "beta"
