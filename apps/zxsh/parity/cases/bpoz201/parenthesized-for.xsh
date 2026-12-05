pure inc(x: Int) -> Int { x + 1 }
for item in ([1] |> map(inc)) { print $item; break }
