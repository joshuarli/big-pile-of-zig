proc foo(flag: Bool) -> Result[Int, Error] {
  if flag { Err(error.failure("bad"))? }
  Ok(2)
}
assert foo(false)? == 2
assert (foo(true) ?? 7) == 7
