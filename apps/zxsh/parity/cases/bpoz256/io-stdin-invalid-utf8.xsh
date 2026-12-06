fp"input".write(b"a\xff\nb\xfe")?
unix.redirect_fd(0, fp"input")?
match io.stdin_line() {
  Ok(line) => print f"ok {line}"
  Err(failure) => print f"failed: {failure.message}"
}
let text = io.stdin_text()?
