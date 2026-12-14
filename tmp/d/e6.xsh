type Stats = {blobs: Map[Any]}
pure empty_stats() -> Stats {
  let m = map.empty()
  let stats = {blobs: m}
  return stats
}
print ${empty_stats().blobs.len()}
