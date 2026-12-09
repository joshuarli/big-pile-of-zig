# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Result[Unit] call through if let.
proc hold() [error] -> Result[Unit] { Ok() }
if let Ok(v) = hold() {
  print "ok"
}
