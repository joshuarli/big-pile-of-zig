type Copied = {bytes: Int, hole_bytes: Int, method: Str, destination_replaced: Bool, reflink_error: Error?, offload_error: Error?}

proc state(e: Error?) -> Str {
  if let found = e { return f"set {found.message}" }
  "none"
}

proc show(outcome: Result[Copied], dir: Path) -> Str {
  match outcome {
    Ok(r) => f"ok bytes {r.bytes} holes {r.hole_bytes} {r.method} replaced {r.destination_replaced} reflink {state(r.reflink_error)} offload {state(r.offload_error)}"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  let src = fp"{dir}/src"
  src.write("hello world", mode: 0o640)
  print show(fs.copy_file(src, fp"{dir}/a"), dir)
  print f"a {fp"{dir}/a".read_text()?} {fs.stat(fp"{dir}/a")?.mode.bit_and(0o777)}"
  print show(fs.copy_file(src, fp"{dir}/a", overwrite: false), dir)
  fp"{dir}/a".write("much longer previous contents")
  print show(fs.copy_file(src, fp"{dir}/a"), dir)
  print f"a {fp"{dir}/a".read_text()?}"
  print show(fs.copy_file(src, fp"{dir}/m", mode: 0o600), dir)
  print f"m {fs.stat(fp"{dir}/m")?.mode.bit_and(0o777)}"
  print show(fs.copy_file(src, fp"{dir}/bad", mode: 0o10000), dir)
  print show(fs.copy_file(src, fp"{dir}/bad", sparse: "maybe"), dir)
  print show(fs.copy_file(src, fp"{dir}/bad", reflink: "sometimes"), dir)
  print show(fs.copy_file(src, fp"{dir}/r", reflink: "always"), dir)
  print f"r exists {fp"{dir}/r".exists()?}"
  print show(fs.copy_file(src, fp"{dir}/r2", reflink: "auto"), dir)
  print show(fs.copy_file(src, src), dir)
  print show(fs.copy_file(dir, fp"{dir}/d"), dir)
  print show(fs.copy_file(fp"{dir}/absent", fp"{dir}/x"), dir)
  print show(fs.copy_file(src, fp"{dir}/no/such/x"), dir)
  fp"{dir}/sub".mkdir()
  print show(fs.copy_file(src, fp"{dir}/sub"), dir)
  fp"{dir}/empty".write("")
  print show(fs.copy_file(fp"{dir}/empty", fp"{dir}/e"), dir)
  print show(fs.copy_file(src, fp"{dir}/s", sparse: "always"), dir)
  print show(fs.copy_file(src, fp"{dir}/n", sparse: "never"), dir)
  let zeros = fp"{dir}/zeros"
  let _ = process.run(process.command_argv(p"/bin/sh", [p"/bin/sh", p"-c", p"head -c 20000 /dev/zero > \"$1\"; printf tail >> \"$1\"", p"sh", zeros]))?
  print show(fs.copy_file(zeros, fp"{dir}/z1", sparse: "always"), dir)
  print f"z1 size {fs.stat(fp"{dir}/z1")?.size}"
  print show(fs.copy_file(zeros, fp"{dir}/z2"), dir)
  fp"{dir}/ro".write("x", mode: 0o400)
  print show(fs.copy_file(src, fp"{dir}/ro"), dir)
  print show(fs.copy_file(src, fp"{dir}/ro", force: true), dir)
  print f"ro {fp"{dir}/ro".read_text()?}"
  fp"{dir}/l1".symlink(to: p"l2")
  fp"{dir}/l2".symlink(to: p"l1")
  print show(fs.copy_file(src, fp"{dir}/l1"), dir)
  print show(fs.copy_file(src, fp"{dir}/l1", force: true), dir)
  fs.mkfifo(fp"{dir}/fifo", 0o600)
  print show(fs.copy_file(fp"{dir}/fifo", fp"{dir}/f2", reflink: "always"), dir)
}
