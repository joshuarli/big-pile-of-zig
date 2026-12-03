pure trim(value: Str) -> Str { "function:" + value }
let explicit = " x " |> trim(_)
let implicit = " x " |> trim()
assert explicit == "function: x "
assert implicit == "x"
