pure f(s: Str) -> Int { s.parse_int()? }
let x = ["1", "x"] |> map { |v| f(v) }
print (x.len())
