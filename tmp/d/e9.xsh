type Stats = {a: Map[Int], b: Map[Str, Bool]}
pure empty_stats() -> Stats {
  let stats = {a: map.empty(), b: map.empty()}
  stats
}
print ${empty_stats().b.len()}
