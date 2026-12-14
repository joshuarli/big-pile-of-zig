let counts = ["a", "a"] |> fold(map.empty()) { |acc, item| acc.set(item, [item]) }
print ${counts.get("a")?.len()}
