type Stats = {blobs: Map[Any]}
pure empty_stats() -> Stats {
  let stats = {blobs: map.empty()}
  return stats
}
print ${empty_stats().blobs.len()}
