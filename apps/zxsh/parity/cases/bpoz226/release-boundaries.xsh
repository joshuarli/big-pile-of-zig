proc accepted(root: FsRoot) [fs, error] -> Result[Unit] {
  root.close()?
  let _ = root.exists(p".")
  Ok()
}
proc inspect() [fs, process, error] -> Result[Unit] {
  var root = fs.tempdir()?
  root.close()?
  root = fs.tempdir()?
  let _ = root.exists(p".")
  let conditional = fs.tempdir()?
  if true { conditional.close() }
  let _ = conditional.exists(p".")
  let looped = fs.tempdir()?
  for _ in [1] { looped.close()? }
  let _ = looped.exists(p".")
  let deferred = fs.tempdir()?
  defer deferred.close()?
  let _ = deferred.exists(p".")
  let borrowed = fs.tempdir()?
  let alias = borrowed
  alias.close()?
  let _ = alias.exists(p".")
  let _ = borrowed.exists(p".")
  let container = { field: fs.tempdir()? }
  let field_alias = container.field
  field_alias.close()?
  let _ = field_alias.exists(p".")
  let roots = [fs.tempdir()?]
  let indexed = roots[0]
  indexed.close()?
  let _ = indexed.exists(p".")
  let nullable: FsRoot? = fs.tempdir()?
  let fallback = nullable ?? fs.tempdir()?
  fallback.close()?
  let _ = fallback.exists(p".")
  let shadowed = fs.tempdir()?
  shadowed.close()?
  { let shadowed = fs.tempdir()?; let _ = shadowed.exists(p".") }
  let child = spawn run /usr/bin/true ?
  let _ = wait [child]
  let _ = child.pid
  let timeout_child = spawn run /usr/bin/true ?
  let _ = process.wait_timeout([timeout_child], 1ms)
  let _ = timeout_child.pid
  Ok()
}
print "checked"
