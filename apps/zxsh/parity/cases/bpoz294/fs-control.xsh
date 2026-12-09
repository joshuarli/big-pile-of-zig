proc show(outcome: Result[Unit], dir: Path) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

proc check(outcome: Result[Bool], dir: Path) -> Str {
  match outcome {
    Ok(value) => f"{value}"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  let file = fp"{dir}/file"
  file.write("content", mode: 0o600)
  print check(fs.access(file), dir)
  print check(fs.access(file, read: true, write: true), dir)
  print check(fs.access(file, execute: true), dir)
  print check(fs.access(file, read: true, execute: true), dir)
  print check(fs.access(dir, execute: true), dir)
  print check(fs.access(fp"{dir}/missing"), dir)
  print check(fs.access(fp"{file}/child"), dir)
  let dangling = fp"{dir}/dangling"
  dangling.symlink(to: p"missing")
  print check(fs.access(dangling), dir)
  print check(fs.access(dangling, follow_symlinks: false), dir)

  print show(fs.sync_path(file), dir)
  print show(fs.sync_path(dir), dir)
  print show(fs.sync_path(file, mode: "data"), dir)
  print show(fs.sync_path(file, mode: "filesystem"), dir)
  print show(fs.sync_path(file, mode: "invalid"), dir)
  print show(fs.sync_path(fp"{dir}/missing"), dir)
  let fifo = fp"{dir}/fifo"
  fs.mkfifo(fifo, 0o600)
  print show(fs.sync_path(fifo), dir)

  let left = fp"{dir}/left"
  let right = fp"{dir}/right"
  left.write("left")
  right.write("right")
  print show(fs.rename_exchange(left, right), dir)
  print f"{left.read_text()?} {right.read_text()?}"
  print show(fs.rename_exchange(left, fp"{dir}/missing"), dir)
  print show(fs.rename_noreplace(left, right), dir)
  print show(fs.rename_noreplace(left, fp"{dir}/moved"), dir)
  print show(fs.rename_noreplace(left, fp"{dir}/again"), dir)
  print f"{fp"{dir}/moved".read_text()?} {left.exists()?}"

  let limits = fs.path_limits(dir)?
  print f"name_max {limits.name_max} path_max {limits.path_max}"
  match fs.path_limits(fp"{dir}/missing") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"limits errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }

  let base = fp"{dir}/base"
  base.mkdir()
  with root = fs.tempdir_in(base)? {
    let held = root.host_path()?
    print f"held {held.parent == base} {held.name.starts_with(".tmp")} {held.name.byte_len()} {fs.stat(held)?.mode.bit_and(0o777)}"
    root.write("note", "kept")
    print root.read_text("note")?
  }
  print f"left behind {fs.children(base)?.collect().len()}"
  match fs.tempdir_in(fp"{dir}/absent") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"tempdir errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR").split(".tmp")[0]}"
  }
}
