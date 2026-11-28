proc helper() {
  run true
}
proc quiet() [] {
  run true
  helper()
}
proc reader() [io] {
  let n = env.int("ZXSH_PARITY_UNSET")?
}
proc fine() [env, error] {
  let n = env.int("ZXSH_PARITY_UNSET")?
}
