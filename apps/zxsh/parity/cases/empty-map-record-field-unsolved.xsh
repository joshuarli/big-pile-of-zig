type Stats = {blobs: Map[Int]}
pure empty_stats() -> Int {
  let stats = {blobs: map.empty()}
  stats.blobs.len()
}
print ${empty_stats()}
