proc read() [fs, env, error] -> Result[Int] {
  tempdir dir {
    tempdir inner {
      return Ok(8)
    }
  }
}
