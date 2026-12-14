proc failing(root: Path) [fs, error] {
  fp"/dev/null/x".mkdir()?
  print "unreached"
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
let c: Builder = failing
let failed = c(p".")
assert failed is Err(_)
print "after propagated failure"
