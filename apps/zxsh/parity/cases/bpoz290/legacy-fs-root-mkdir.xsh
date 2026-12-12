proc old(root: FsRoot) [fs, error] {
  fs.root_mkdir(root, p"nested", parents: true)?
}
