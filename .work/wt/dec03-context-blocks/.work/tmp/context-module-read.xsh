proc read_plugin() [fs, error] -> Result[Unit] {
  ctx "load plugin" { let _ = module.load(p"context-absent.xsh")? }
  return Ok()
}
ctx "entry" { read_plugin()? }
