pure count() -> Int {
  let counts = ["one", "two", "one"] |> fold(map.empty()) { |acc, item|
    acc.set(item, (acc.get(item) ?? 0) + 1)
  }
  counts.get("one") ?? 0
}
print ${count()}
