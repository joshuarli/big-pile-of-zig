proc read(early: Bool) [fs, env, error] -> Result[Int] {
  tempdir dir {
    return Ok(8) when early
    7
  }
}
print ${read(false)?}
print ${read(true)?}
