proc show(outcome: Result[Unit]) -> Str {
  match outcome {
    Ok(_) => "ok"
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message}"
  }
}

proc mode_of(meta: FsStat) -> Int {
  meta.mode.bit_and(0o7777)
}

tempdir dir {
  let root = fs.tempdir_in(dir)?
  let base = root.host_path()?
  print show(root.mkdir(r"plain"))
  print f"plain {mode_of(fs.stat(fp"{base}/plain")?)}"
  print show(root.mkdir(r"exact", mode: 0o2751))
  print f"exact {mode_of(fs.stat(fp"{base}/exact")?)}"
  print show(root.mkdir(r"plain"))
  print show(root.mkdir(r"missing/leaf"))
  print show(root.mkdir(r"deep/er/tree", mode: 0o700, parents: true))
  print f"deep {mode_of(fs.stat(fp"{base}/deep")?)} {mode_of(fs.stat(fp"{base}/deep/er/tree")?)}"
  print show(root.mkdir(r"deep/er/tree", parents: true))
  print show(root.mkdir(r"./dot/./x", mode: 0o755, parents: true))
  print show(root.mkdir(r"bad", mode: 0o10000))
  print show(root.mkdir(r"bad", mode: -1))
  fp"{base}/file".write("x")
  print show(root.mkdir(r"file/sub"))
  print show(root.mkdir(r"file/sub", parents: true))
  print show(root.mkdir(r"file"))
  let kept: FsStat = fs.stat(fp"{base}/exact")?
  print f"kind {kept.kind}"
  root.close()?
  print show(root.mkdir(r"after"))
}
