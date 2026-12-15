# Signature probing, filesystem tags and swap headers on image files.
proc show(name: Str) [process] {
  let path = fp"{name}"
  match linux.blkid(path) {
    Ok(info) => print "blkid $name: ${info.type}|${info.label}|${info.part_table_type}"
    Err(e) => print "blkid $name: ${e.message}"
  }
  match linux.block_signatures(path) {
    Ok(found) => {
      for s in found { print "sig $name: ${s.offset} ${s.type} ${s.kind} ${s.magic.len()}" }
    }
    Err(e) => print "sig $name: ${e.message}"
  }
}

fp"xfs.img".write(b"XFSBowned-payload")
show("xfs.img")
fp"fat.img".write(b"")
fp"fat.img".truncate(8192)
show("fat.img")
fp"swap.img".write(b"")
fp"swap.img".truncate(1048576)
match linux.mkswap(fp"swap.img") {
  Ok(_) => print "mkswap ok"
  Err(e) => print "mkswap: ${e.message}"
}
show("swap.img")
match linux.wipe_block_signatures(fp"swap.img", [4086, 4096]) {
  Ok(_) => print "wiped"
  Err(e) => print "wipe: ${e.message}"
}
linux.wipe_block_signatures(fp"swap.img", [4086])?
show("swap.img")
fp"small.img".write(b"tiny")
match linux.mkswap(fp"small.img") {
  Ok(_) => print "mkswap ok"
  Err(e) => print "mkswap: ${e.message}"
}
fp"dir".mkdir()?
show("dir")
show("missing.img")
for name in ["xfs.img", "missing.img"] {
  match linux.blockdev_info(fp"{name}") {
    Ok(info) => print "info ${info.size_bytes}"
    Err(e) => print "info $name: ${e.message}"
  }
  match linux.blockdev_flush(fp"{name}") {
    Ok(_) => print "flushed"
    Err(e) => print "flush $name: ${e.message}"
  }
  match linux.fstrim(fp"{name}", length: 0) {
    Ok(n) => print "trimmed $n"
    Err(e) => print "trim $name: ${e.message}"
  }
  match linux.umount(fp"{name}", lazy: true) {
    Ok(_) => print "unmounted"
    Err(e) => print "umount $name: ${e.message}"
  }
}
for name in ["xfs.img", "fat.img", "swap.img", "small.img"] { fp"{name}".remove()? }
fp"dir".remove()?
