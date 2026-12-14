let seed: Map[Int] = map.empty()
let counts = ["one", "two", "one"] |> fold(seed) { |acc, item|
  acc.set(item, (acc.get(item) ?? 0) + 1)
}
print ${counts.get("one") ?? 0}
