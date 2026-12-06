proc show(outcome: Result[Unit], dir: Path) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  let file = fp"{dir}/file"
  file.write("content")
  let meta = fs.stat(file)?
  print show(fs.set_owner(file), dir)
  print show(fs.set_owner(file, uid: meta.uid, gid: meta.gid), dir)
  print show(fs.set_owner(file, gid: meta.gid), dir)
  print show(fs.set_owner(file, uid: null, gid: null), dir)
  print show(fs.set_owner(file, uid: -1), dir)
  print show(fs.set_owner(file, gid: 4294967295), dir)
  print show(fs.set_owner(file, uid: 4294967296), dir)
  print show(fs.set_owner(fp"{dir}/missing", uid: meta.uid), dir)
  let link = fp"{dir}/link"
  link.symlink(to: p"missing")
  print show(fs.set_owner(link, uid: meta.uid), dir)
  print show(fs.set_owner(link, uid: meta.uid, follow_symlinks: true), dir)
  print f"unchanged {fs.stat(file)?.uid == meta.uid} {fs.stat(file)?.gid == meta.gid}"
}
