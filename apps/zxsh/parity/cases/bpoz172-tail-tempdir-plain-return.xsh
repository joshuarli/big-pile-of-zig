proc read() [fs, env, error] -> Int {
  tempdir dir {
    return 8
  }
}

proc grouped() [fs, error] -> Int {
  (tempdir dir { return 8 })
}
