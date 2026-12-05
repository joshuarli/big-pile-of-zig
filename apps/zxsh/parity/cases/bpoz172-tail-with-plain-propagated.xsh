proc read(root: FsRoot, early: Bool) [fs, env, error] -> Int {
  with held = root {
    return 8 when early
    7
  }?
}
let first = fs.open_root(p".")?
let second = fs.open_root(p".")?
print ${read(first, false)} ${read(second, true)}
