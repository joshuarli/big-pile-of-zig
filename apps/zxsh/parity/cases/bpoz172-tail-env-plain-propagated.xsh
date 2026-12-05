proc read(early: Bool) [fs, env, error] -> Int {
  env ({BPOZ172_TEST: "yes"}) {
    return 8 when early
    7
  }?
}
print ${read(false)} ${read(true)}
