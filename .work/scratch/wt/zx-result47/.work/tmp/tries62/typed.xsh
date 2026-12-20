error Stop = Bad(message: Str)
let x: Result[List[Int], Stop] = try { [1, 2] |> repeat(9223372036854775807) }
print ${x is Err(_)}
