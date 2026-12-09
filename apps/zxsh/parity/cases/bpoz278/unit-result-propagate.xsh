# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Result[Unit] call through `?` binds Unit.
proc hold() [error] -> Result[Unit] { Ok() }
proc main() [error] {
  let r = hold()?
  print "done"
}
