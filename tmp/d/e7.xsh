type Stats = {blobs: Map[Any], n: Int}
pure empty_stats() -> Stats {
  let stats = {blobs: map.empty(), n: 1}
  stats
}
print ${empty_stats().blobs.len()}
