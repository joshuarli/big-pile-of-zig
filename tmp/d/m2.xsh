let counts: Map[Int] = ["one", "two", "one"] |> fold(map.empty()) { |acc, item|
  acc.set(item, (acc.get(item) ?? 0) + 1)
}
print ${counts.get("one") ?? 0}
