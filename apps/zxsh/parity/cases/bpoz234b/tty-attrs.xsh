let fd = unix.open_fd(p"/dev/null")?
match unix.tty_attrs(fd) {
  Ok(attrs) => print f"null: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"null: {failure.message}"
}
match unix.tty_attrs(fd: fd) {
  Ok(attrs) => print f"named: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"named: {failure.message}"
}
match unix.tty_attrs(-1) {
  Ok(attrs) => print f"negative: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"negative: {failure.message}"
}
match unix.tty_attrs(2147483648) {
  Ok(attrs) => print f"wide: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"wide: {failure.message}"
}
unix.dup_fd(fd, 0)?
match unix.tty_attrs() {
  Ok(attrs) => print f"stdin: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"stdin: {failure.message}"
}
let terminal = if let Ok(_) = unix.tty_attrs(0) { true } else { false }
print f"terminal {terminal}"
match unix.tty() {
  Ok(name) => print f"name {name}"
  Err(failure) => print f"tty: {failure.message}"
}
unix.close_fd(fd)?
match unix.tty_attrs(fd) {
  Ok(attrs) => print f"closed: {attrs.echo} {attrs.control_chars.len() > 0}"
  Err(failure) => print f"closed: {failure.message}"
}
