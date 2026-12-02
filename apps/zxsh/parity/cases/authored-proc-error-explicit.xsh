proc branch(flag, value) -> Result[Int, Error] {
  if flag { Ok(1) } else { Err("declined") }
}
