proc stage(root: Path) [fs, error] {
  fs.symlink(root.parent(), "link-name")
}
