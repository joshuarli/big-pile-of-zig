proc finish() [fs, error] -> Result[FsRoot] {
  let root = fs.tempdir()?
  return Ok({ closed: root.close(), root }.root)
}
