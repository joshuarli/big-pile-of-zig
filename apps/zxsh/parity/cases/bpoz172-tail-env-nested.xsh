proc read() [fs, env, error] -> Result[Int] {
  env ({BPOZ172_TEST: "yes"}) {
    env ({BPOZ172_TEST: "yes"}) {
      return Ok(8)
    }
  }
}
