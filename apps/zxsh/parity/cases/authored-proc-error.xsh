proc branch(flag, value) { if flag { Ok(value) } else { Err("declined") } }
proc early(flag, value) {
  if flag { return Err(7) }
  return Ok(value)
}
match branch(true, "kept") {
  Ok(value) => { print $value }
  Err(failure) => { print ${failure.message} }
}
match branch(false, "ignored") {
  Ok(value) => { print $value }
  Err(failure) => { print ${failure.message} }
}
match early(true, "ignored") {
  Ok(value) => { print $value }
  Err(failure) => { print ${failure.message} }
}
