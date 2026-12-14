let counts = ["a", "a"] |> fold(map.empty()) { |acc, item| acc.set(item, (acc.get(item) ?? 0) + 1) }
let u: Map[UInt] = counts
print ${u.len()}
