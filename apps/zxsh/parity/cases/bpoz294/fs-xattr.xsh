proc user_names(names: List[Str]) -> Str {
  var kept: List[Str] = []
  for name in names {
    if name.starts_with("user.") { kept += [name] }
  }
  kept.join(",")
}

proc show(outcome: Result[Unit], dir: Path) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  let file = fp"{dir}/file"
  file.write("content")
  let payload = bytes.concat([b"head\0", bytes.zero(8)?, b"\xfftail"])
  print show(fs.xattr_set(file, "user.zeta", payload, mode: "create"), dir)
  print show(fs.xattr_set(file, "user.alpha", b"a"), dir)
  print show(fs.xattr_set(file, "user.zeta", b"again", mode: "create"), dir)
  print show(fs.xattr_set(file, "user.none", b"x", mode: "replace"), dir)
  print show(fs.xattr_set(file, "user.zeta", b"x", mode: "append"), dir)
  print show(fs.xattr_set(file, "user.bad\0name", b"x"), dir)
  print f"same {fs.xattr_get(file, "user.zeta")? == payload}"
  print user_names(fs.xattr_list(file)?)
  print show(fs.xattr_set(file, "user.zeta", b"", mode: "replace"), dir)
  print f"empty {fs.xattr_get(file, "user.zeta")?.len()}"
  print show(fs.xattr_remove(file, "user.zeta"), dir)
  print show(fs.xattr_remove(file, "user.zeta"), dir)
  print show(fs.xattr_remove(file, "user.bad\0name"), dir)
  match fs.xattr_get(file, "user.zeta") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"get errno {failure.errno ?? -1}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
  match fs.xattr_get(file, "user.bad\0name") {
    Ok(_) => print "unexpected"
    Err(failure) => print f"get errno {failure.errno ?? -1}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
  let missing = fp"{dir}/missing"
  match fs.xattr_list(missing) {
    Ok(_) => print "unexpected"
    Err(failure) => print f"list errno {failure.errno ?? -1} {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
  print show(fs.xattr_remove(missing, "user.alpha"), dir)
  print show(fs.xattr_set(missing, "user.alpha", b"x"), dir)
  let link = fp"{dir}/link"
  link.symlink(to: p"file")
  print f"through link {fs.xattr_get(link, "user.alpha")? == b"a"}"
  print f"link own [{user_names(fs.xattr_list(link, follow_symlinks: false)?)}]"
  match fs.xattr_get(link, "user.alpha", follow_symlinks: false) {
    Ok(_) => print "unexpected"
    Err(failure) => print f"nofollow errno {failure.errno ?? -1}"
  }
  print show(fs.xattr_set(link, "user.own", b"l", follow_symlinks: false), dir)
  print show(fs.xattr_remove(link, "user.own", follow_symlinks: false), dir)
  print user_names(fs.xattr_list(file)?)
}
let _ = fs.xattr_get(p"absent", "user.alpha")?
