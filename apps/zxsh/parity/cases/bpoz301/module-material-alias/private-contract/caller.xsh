let root=process.script_path()?.parent
type BadPackage = module {
  export proc build(path: Path) -> Result[Unit, Error]
}
let loaded = module.load(fp"{root}/package.xsh")?
match loaded.require(BadPackage) {
  Err(error) => { assert error is MismatchedExport; print "refused" }
  Ok(_) => assert false
}
