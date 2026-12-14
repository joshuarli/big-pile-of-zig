let counts = [1] |> fold(map.empty()) { |acc, item| acc.set(item, true) }
print ${counts.len()}
