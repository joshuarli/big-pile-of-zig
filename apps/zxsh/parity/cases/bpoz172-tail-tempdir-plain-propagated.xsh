proc read(early: Bool) [fs, env, error] -> Int {
  tempdir dir {
    return 8 when early
    7
  }?
}
print ${read(false)} ${read(true)}
