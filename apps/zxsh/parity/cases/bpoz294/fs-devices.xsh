proc show(outcome: Result[Unit], dir: Path) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

for pair in [[0, 0], [1, 2], [8, 1], [255, 16777215], [256, 3], [7, 16777216], [4095, 255], [4294967295, 4294967295]] {
  let dev = fs.makedev(pair[0], pair[1])
  print f"makedev {pair[0]} {pair[1]} = {dev} major {fs.dev_major(dev)} minor {fs.dev_minor(dev)}"
}
for dev in [-1, 4294967296, 9223372036854775807, -9223372036854775807, 16777217] {
  print f"dev {dev} major {fs.dev_major(dev)} minor {fs.dev_minor(dev)}"
}

tempdir dir {
  print show(fs.mknod(fp"{dir}/fifo", "fifo", 0o640), dir)
  print f"{fs.stat(fp"{dir}/fifo")?.kind} {fs.stat(fp"{dir}/fifo")?.mode.bit_and(0o777)}"
  print show(fs.mknod(fp"{dir}/plain", "file", 0o600), dir)
  print f"{fs.stat(fp"{dir}/plain")?.kind} {fs.stat(fp"{dir}/plain")?.size}"
  print show(fs.mknod(fp"{dir}/plain", "file", 0o600), dir)
  print show(fs.mknod(fp"{dir}/fifo", "fifo", 0o600), dir)
  print show(fs.mknod(fp"{dir}/sock", "socket", 0o600), dir)
  print show(fs.mknod(fp"{dir}/other", "pipe", 0o600), dir)
  print show(fs.mknod(fp"{dir}/other", "fifo", 0o10000), dir)
  print show(fs.mknod(fp"{dir}/other", "fifo", -1), dir)
  print show(fs.mknod(fp"{dir}/other", "fifo", 0o600, major: 1), dir)
  print show(fs.mknod(fp"{dir}/other", "char", 0o600, major: -1), dir)
  print show(fs.mknod(fp"{dir}/other", "char", 0o600, minor: 4294967296), dir)
  print show(fs.mknod(fp"{dir}/missing/fifo", "fifo", 0o600), dir)
  print f"other exists {fp"{dir}/other".exists()?}"

  let sparse = fp"{dir}/sparse"
  sparse.write("")
  print fs.data_ranges(sparse)?.len()
  let dense = fp"{dir}/dense"
  dense.write("0123456789")
  for range in fs.data_ranges(dense)? {
    print f"range {range.offset} {range.length}"
  }
  match fs.data_ranges(fp"{dir}/absent") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"ranges errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}
