# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Result[Unit] call matched on Ok and Err.
proc hold() [error] -> Result[Unit] { Ok() }
match hold() {
  Ok(v) => print "ok"
  Err(e) => print "err"
}
