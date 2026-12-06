proc read(root: FsRoot, early: Bool) [fs, env, error] -> Result[Int] {
  with held = root {
    return Ok(8) when early
    7
  }
}
let root = fs.open_root(p".")?
print ${read(root, false)?}
let second = fs.open_root(p".")?
print ${read(second, true)?}

proc returned(root: FsRoot) [fs, error] -> Result[Int] {
  with held = root { return 9 }?
}
print ${returned(fs.open_root(p".")?)?}
