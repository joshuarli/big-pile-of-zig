proc read() [fs, env, error] -> Int {
  env ({BPOZ172_TEST: "yes"}) {
    return 8
  }
}

proc grouped() [env, error] -> Int {
  (env ({BPOZ172_TEST: "yes"}) { return 8 })
}
