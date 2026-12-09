let pty = unix.open_pty()?
let attrs = unix.tty_attrs(pty.replica)?
print "before"
match unix.set_tty_attrs({...attrs, control_chars: [300]}, fd: pty.replica) {
  Ok(_) => print "wide char: ok"
  Err(failure) => print f"wide char: {failure.message}"
}
