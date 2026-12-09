let pty = unix.open_pty()?
let attrs = unix.tty_attrs(pty.replica)?
print "before"
match unix.set_tty_attrs({...attrs, iflag: -1}, fd: pty.replica) {
  Ok(_) => print "negative flag: ok"
  Err(failure) => print f"negative flag: {failure.message}"
}
