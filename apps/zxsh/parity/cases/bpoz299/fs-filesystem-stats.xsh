proc main() [fs, error] {
  let stats = fs.filesystem_stats(p"/")?
  let raw = fs.statvfs(p"/")?
  assert stats.blocks_1k == raw.blocks * raw.fragment_size / 1024
  assert stats.available_1k <= stats.blocks_1k
  assert stats.used_1k <= stats.blocks_1k
  assert stats.capacity_percent >= 0 and stats.capacity_percent <= 100
  print "ok"
  let missing = fs.filesystem_stats(p"/definitely-missing-bpoz")
  match missing {
    Ok(_) => print "unexpected",
    Err(failure) => print f"{failure.errno ?? -1}",
  }
}
