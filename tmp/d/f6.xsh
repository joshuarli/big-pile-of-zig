let counts = ["a"] |> fold(map.empty()) { |acc, item|
  let n = acc.get(item) ?? "z"
  acc.set(item, n + item)
}
for k in counts.keys() { print "$k ${counts.get(k) ?? ""}" }
