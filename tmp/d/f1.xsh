let counts = ["a", "b"] |> fold(map.empty()) { |acc, item| acc.set(item, 1.5) }
print ${counts.get("a") ?? 0.0}
