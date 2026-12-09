proc read(early: Bool) [fs, env, error] -> Result[Int] {
  env ({BPOZ172_TEST: "yes"}) {
    return Ok(8) when early
    7
  }
}
print ${read(false)?}
print ${read(true)?}

proc returned() [env, error] -> Result[Int] {
  env ({BPOZ172_TEST: "yes"}) { return 9 }?
}
print ${returned()?}
