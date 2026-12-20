pure f(s: Str) -> Int { s.parse_int()? }
let v = ["2", "bad"] |> map { |x| f(x) }
print unreachable
