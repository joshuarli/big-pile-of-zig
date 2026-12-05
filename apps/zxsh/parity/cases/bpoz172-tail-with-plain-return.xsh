proc read(root: FsRoot) [fs, env, error] -> Int {
  with held = root {
    return 8
  }
}

proc grouped(root: FsRoot) [fs, error] -> Int {
  (with held = root { return 8 })
}
