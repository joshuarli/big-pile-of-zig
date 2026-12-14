let counts = ["a"] |> fold(map.empty()) { |acc, item| acc.set(item, 1).set(1, 2) }
print ${counts.len()}
