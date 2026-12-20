let missing = try run.stream --text /xsh-definitely-missing-command
let values = missing |> drop(1) |> take(1)
