proc show(outcome: Result[Unit]) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
  }
}

tempdir dir {
  let file = fp"{dir}/f"
  file.write("x")
  let me = user.current()?
  let root = user.by_uid(0)?
  print show(fs.chown(file, me))
  print show(fs.chown(file, root))
  print show(fs.chown(fp"{dir}/absent", me))
  let mine = group.by_gid(fs.stat(file)?.gid)?
  print show(fs.chgrp(file, mine))
  print show(fs.chgrp(file, group.by_gid(0)?))
  print show(fs.chgrp(fp"{dir}/absent", mine, follow_symlinks: true))
  fp"{dir}/link".symlink(to: p"f")
  print show(fs.chown(fp"{dir}/link", me, follow_symlinks: true))
  print show(fs.chown(fp"{dir}/link", root, follow_symlinks: false))
  print show(fs.chown(file, {name: "x", uid: -1, gid: 0, home: p"/", shell: "sh"}))
  print show(fs.chgrp(file, {name: "x", gid: 4294967296, members: []}))
  print f"owner kept {fs.stat(file)?.uid == me.uid}"
}
