proc read_plugin() [fs, error] -> Result[Unit] {
  ctx "load plugin" { let _ = module.load(p"context-absent.xsh")? }
  return Ok()
}
let result = read_plugin()
if let Err(failure) = result {
  assert failure.message == "failed to read module: No such file or directory (os error 2) (ctx: load plugin)"
} else {
  assert false
}
ctx "entry" { read_plugin()? }
