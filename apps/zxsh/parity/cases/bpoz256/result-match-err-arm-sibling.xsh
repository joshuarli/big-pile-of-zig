var written = Ok(0)
written = match fp"nope".read_text() {
  Ok(_) => Ok(0)
  Err(failure) => Err(failure)
}
if let Err(failure) = written { print f"failed: {failure.message}" }
let copied = match fp"nope".read_text() {
  Ok(text) => Ok(text.byte_len())
  Err(failure) => Err(failure)
}
print ${copied ?? 5}
let first = match fp"nope".read_text() {
  Err(failure) => Err(failure)
  Ok(_) => Ok(0)
}
print ${first ?? 7}
