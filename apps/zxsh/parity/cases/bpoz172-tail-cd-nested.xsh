proc read() [fs, env, error] -> Result[Int] {
  cd (p".") {
    cd (p".") {
      return Ok(8)
    }
  }
}
