proc classify(code: Int) -> Result[Str] {
  let s = try run.text sh -c f"echo out; exit {code}"
  if let Err(failure) = s { return Ok(f"caught {failure.message.starts_with("`sh` exited")}") }
  Ok(f"ran {s?.trim()}")
}
print classify(0)?
print classify(2)?
