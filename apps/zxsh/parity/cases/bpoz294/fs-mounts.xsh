proc line(m: FsMount) -> Str {
  f"{m.filesystem} on {m.mounted_on} type {m.fstype} dev {m.device} ro {m.readonly} blocks {m.blocks_1k} sane {m.used_1k + m.available_1k <= m.blocks_1k + m.blocks_1k} {m.capacity_percent >= 0 and m.capacity_percent <= 100} {m.files_used + m.files_free == m.files}"
}

tempdir dir {
  print line(fs.mount_for(dir)?)
  print line(fs.mount_for(p"/")?)
  print line(fs.mount_for(p"/dev")?)
  match fs.mount_for(fp"{dir}/absent") {
    Ok(m) => print f"absent ok {m.mounted_on}"
    Err(failure) => print f"absent failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
  }
  for m in fs.mounts()? {
    print line(m)
  }
}
