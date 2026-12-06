proc show(outcome: Result[Unit]) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
  }
}

tempdir dir {
  let stats = fs.statvfs(dir)?
  print f"positive {stats.block_size > 0} {stats.fragment_size > 0} {stats.blocks > 0} {stats.files > 0} {stats.name_max > 0}"
  print f"ordered {stats.blocks_free <= stats.blocks} {stats.blocks_available <= stats.blocks_free} {stats.files_free <= stats.files}"
  print f"flags {stats.readonly} {stats.nosuid} {stats.nodev} {stats.noexec} magic {stats.type_magic == null}"
  print f"same fsid {fs.statvfs(dir)?.fsid == stats.fsid}"
  match fs.statvfs(p"no/such/dir") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"statvfs failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
  }
  fp"{dir}/f".write("x")
  print show(fs.fsync(fp"{dir}/f"))
  print show(fs.fsync(dir))
  print show(fs.fsync(p"no/such/file"))
  print show(fs.sync())
  let _: Int = fs.statvfs(dir)?.flags
}
