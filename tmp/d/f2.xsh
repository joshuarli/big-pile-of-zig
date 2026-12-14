let counts = [1, 2] |> fold(map.empty()) { |acc, item| acc.set(item, "x") }
print ${counts.len()}
