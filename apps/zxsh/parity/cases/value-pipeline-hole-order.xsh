proc mark(label: Str) [] -> Str { print $label; label }
pure join(first: Str, second: Str, third: Str) -> Str { first + second + third }
let result = mark("input") |> join(mark("first"), _, mark("last"))
print $result
