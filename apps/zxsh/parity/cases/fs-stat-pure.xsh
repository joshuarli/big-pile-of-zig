pure f() -> Result[Int] {
  Ok(fs.stat(p".")?.size)
}
