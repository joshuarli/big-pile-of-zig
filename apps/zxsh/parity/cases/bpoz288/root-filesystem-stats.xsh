let root = fs.tempdir()?
defer root.close()?
let stats = root.filesystem_stats(p".")?
print $stats.state ((stats.total_bytes ?? 0) > 0)
print (root.filesystem_stats(p"missing")?.state)
