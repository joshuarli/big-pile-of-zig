proc read() [fs, env, error] -> Int {
  cd (p".") {
    return 8
  }
}

proc grouped() [env, error] -> Int {
  (cd (p".") { return 8 })
}
