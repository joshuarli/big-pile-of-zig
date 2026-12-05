proc read(early: Bool) [fs, env, error] -> Int {
  cd (p".") {
    return 8 when early
    7
  }?
}
print ${read(false)} ${read(true)}
