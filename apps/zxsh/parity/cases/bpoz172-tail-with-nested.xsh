proc read(root: FsRoot) [fs, env, error] -> Result[Int] {
  with held = root {
    with inner = held {
      return Ok(8)
    }
  }
}
