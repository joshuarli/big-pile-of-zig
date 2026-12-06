pure join_ints(items: List[Int]) -> Str { return [f"{item}" for item in items].join(",") }
let pty = unix.open_pty()?
let attrs = unix.tty_attrs(pty.replica)?
proc show_parts(label: Str, iflag: Int, oflag: Int, cflag: Int, lflag: Int, raw: Bool, echo: Bool, crnl: Bool, chars: List[Int]) [io] {
  print f"{label}: i={iflag} o={oflag} c={cflag} l={lflag} raw={raw} echo={echo} crnl={crnl}"
  print f"{label} cc: {join_ints(chars)}"
}
show_parts("start", attrs.iflag, attrs.oflag, attrs.cflag, attrs.lflag, attrs.raw, attrs.echo, attrs.crnl, attrs.control_chars)
for mode in ["raw", "cooked", "cbreak", "sane"] {
  let changed = unix.tty_mode(attrs, mode)?
  show_parts(mode, changed.iflag, changed.oflag, changed.cflag, changed.lflag, changed.raw, changed.echo, changed.crnl, changed.control_chars)
  unix.set_tty_attrs(changed, fd: pty.replica)?
  show_parts(f"{mode} applied", unix.tty_attrs(pty.replica)?.iflag, unix.tty_attrs(pty.replica)?.oflag, unix.tty_attrs(pty.replica)?.cflag, unix.tty_attrs(pty.replica)?.lflag, unix.tty_attrs(pty.replica)?.raw, unix.tty_attrs(pty.replica)?.echo, unix.tty_attrs(pty.replica)?.crnl, unix.tty_attrs(pty.replica)?.control_chars)
}
match unix.tty_mode(attrs, "bogus") {
  Ok(_) => print "bogus: ok"
  Err(failure) => print f"bogus: {failure.message}"
}
unix.set_tty_attrs(attrs, fd: pty.replica, when: "drain")?
unix.set_tty_attrs(attrs, pty.replica, "flush")?
show_parts("restored", unix.tty_attrs(pty.replica)?.iflag, unix.tty_attrs(pty.replica)?.oflag, unix.tty_attrs(pty.replica)?.cflag, unix.tty_attrs(pty.replica)?.lflag, unix.tty_attrs(pty.replica)?.raw, unix.tty_attrs(pty.replica)?.echo, unix.tty_attrs(pty.replica)?.crnl, unix.tty_attrs(pty.replica)?.control_chars)
match unix.set_tty_attrs(attrs, fd: pty.replica, when: "later") {
  Ok(_) => print "later: ok"
  Err(failure) => print f"later: {failure.message}"
}
let devnull = unix.open_fd(p"/dev/null")?
match unix.set_tty_attrs(attrs, fd: devnull) {
  Ok(_) => print "null: ok"
  Err(failure) => print f"null: {failure.message}"
}
match unix.set_tty_attrs(attrs, fd: -1) {
  Ok(_) => print "negative: ok"
  Err(failure) => print f"negative: {failure.message}"
}
test.error_kind(unix.tty_mode(attrs, "bogus"), "invalid-argument")?
test.error_kind(unix.set_tty_attrs(attrs, fd: devnull), "unix-tty-attrs")?
test.error_kind(unix.set_tty_attrs(attrs, fd: pty.replica, when: "later"), "invalid-argument")?
let table = unix.tty_table()
print f"flags {table.flags.len()} chars {table.chars.len()} speeds {table.speeds.len()}"
for flag in table.flags { print f"{flag.name} {flag.field} {flag.mask} {flag.value} {flag.sane}" }
for char in table.chars { print f"{char.name} {char.index} {char.sane}" }
print ${join_ints(table.speeds)}
pure flags_of(t: Record) -> Result[Int] { return Ok(unix.tty_mode(t, "raw")?.lflag) }
pure count() -> Int { return unix.tty_table().flags.len() }
print ${flags_of(attrs)?} ${count()}
unix.close_fd(devnull)?
unix.close_fd(pty.replica)?
unix.close_fd(pty.master)?
