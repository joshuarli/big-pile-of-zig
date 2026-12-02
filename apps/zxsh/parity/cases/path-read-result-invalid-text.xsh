p"sample.txt".write(b"valid\xFF")
match p"sample.txt".read_text() {
  Ok(text) => { print $text }
  Err(failure) => { print $failure.message; print ${failure.errno ?? 0} }
}
