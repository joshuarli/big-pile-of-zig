let counts = ["one", "two", "one"] |> fold(map.empty()) { |acc, item|
  acc.set(item, (acc.get(item) ?? 0) + 1)
}
print ${counts.get("one") ?? 0}
let ratios = ["a", "b"] |> fold(map.empty()) { |acc, item| acc.set(item, 1.5) }
print ${ratios.get("b") ?? 0.0}
type Stats = {blobs: Map[Any], total: Int}
pure empty_stats() -> Stats {
  let stats = {blobs: map.empty(), total: 0}
  return stats
}
print ${empty_stats().blobs.len()}
