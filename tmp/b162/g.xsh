proc inner() [error] -> Result[Unit] {
  error.fail("boom")
}
proc declared(root: Path) [fs, error] -> Result[Unit] {
  inner()?
  Ok()
}
proc implicit(root: Path) [fs, error] {
  inner()?
  print "unreached"
}
proc implicit_tail(root: Path) [fs, error] {
  print "tail"
  inner()
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
assert declared(p".") is Err(_)
print "declared converted"
let c: Builder = implicit
assert c(p".") is Err(_)
print "implicit converted"
let t: Builder = implicit_tail
assert t(p".") is Err(_)
print "tail converted"
