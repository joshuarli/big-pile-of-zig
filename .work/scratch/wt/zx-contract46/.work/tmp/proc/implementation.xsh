##! Procedure fixture.
## Writes the marker.
export proc build(root: Path) [fs, error] -> Result[Path, Error] {
  let marker = fp"{root}/marker"
  marker.write("success")?
  marker
}
